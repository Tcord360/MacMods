// Converts a video with the Mac's own video chip: a light copy for the desktop, or the kind of file
// macOS wants for its moving wallpapers.
//
// Based on Transcoder.swift from Loomwall (https://github.com/vasuag09/Loomwall), copyright (c) 2026
// Vasu Agrawal, MIT License: see LICENSE-Loomwall.txt.

import AppKit
import AVFoundation
import CoreImage
import VideoToolbox

enum VideoEncoder {
    enum Purpose {
        case desktop(longEdge: Int, rate: Int)
        /// 10-bit HEVC with temporal layers, which macOS uses to slow its moving wallpapers down smoothly.
        case lockScreen(longEdge: Int, rate: Int)
    }

    /// The biggest screen in pixels. More than that only costs energy.
    @MainActor static var screenEdge: Int {
        min(3840, NSScreen.screens.map { Int(max($0.frame.width, $0.frame.height) * $0.backingScaleFactor) }.max() ?? 2560)
    }

    static func encode(_ input: URL, to output: URL, for purpose: Purpose,
                       progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let asset = AVURLAsset(url: input)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw WallpaperError.noVideo }
        let (natural, transform, rate) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate)
        let duration = try await asset.load(.duration).seconds

        let longEdge: Int, maxRate: Double, layered: Bool
        switch purpose {
        case .desktop(let edge, let rate): (longEdge, maxRate, layered) = (edge, Double(rate), false)
        case .lockScreen(let edge, let rate): (longEdge, maxRate, layered) = (edge, Double(rate), true)
        }
        let turned = natural.applying(transform)
        let scale = min(1, Double(longEdge) / Double(max(abs(turned.width), abs(turned.height))))
        let width = Int((abs(turned.width) * scale / 2).rounded()) * 2
        let height = Int((abs(turned.height) * scale / 2).rounded()) * 2
        let fps = max(1, Int(min(rate > 0 ? Double(rate) : 30, maxRate).rounded()))

        let composition = try await AVMutableVideoComposition.videoComposition(with: asset, applyingCIFiltersWithHandler: { request in
            let image = request.sourceImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
            request.finish(with: image, context: nil)
        })
        composition.renderSize = CGSize(width: width, height: height)
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        // Otherwise the frames keep the original's timing, whatever frameDuration says.
        composition.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid

        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: asset) } catch { throw WallpaperError.read(error.localizedDescription) }
        let frames = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: layered
                ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
        ])
        frames.videoComposition = composition
        frames.alwaysCopiesSampleData = false
        guard reader.canAdd(frames) else { throw WallpaperError.read("unsupported track") }
        reader.add(frames)

        try? FileManager.default.removeItem(at: output)
        let writer: AVAssetWriter
        do { writer = try AVAssetWriter(outputURL: output, fileType: .mov) } catch { throw WallpaperError.write(error.localizedDescription) }

        let job = EncodingJob(reader: reader, frames: frames, writer: writer, width: width, height: height, fps: fps,
                              layered: layered, duration: duration, progress: progress)
        do {
            // Reading and encoding block, so they get a thread of their own.
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                DispatchQueue.global(qos: .utility).async { done.resume(with: Result { try job.run() }) }
            }
            await writer.finishWriting()
            guard writer.status == .completed else { throw WallpaperError.write(writer.error?.localizedDescription ?? "unknown") }
        } catch {
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: output)
            throw error
        }
        progress(1)
    }
}

/// One conversion. The reading loop and the encoder's callback only share `failure`, behind a lock.
private final class EncodingJob: @unchecked Sendable {
    let reader: AVAssetReader
    let frames: AVAssetReaderOutput
    let writer: AVAssetWriter
    let width: Int, height: Int, fps: Int
    let layered: Bool
    let duration: Double
    let progress: @Sendable (Double) -> Void

    private let lock = NSLock()
    private var failure: Error?

    init(reader: AVAssetReader, frames: AVAssetReaderOutput, writer: AVAssetWriter, width: Int, height: Int, fps: Int,
         layered: Bool, duration: Double, progress: @escaping @Sendable (Double) -> Void) {
        self.reader = reader; self.frames = frames; self.writer = writer
        self.width = width; self.height = height; self.fps = fps
        self.layered = layered; self.duration = duration; self.progress = progress
    }

    private func fail(_ error: Error) { lock.withLock { failure = failure ?? error } }
    private var failed: Error? { lock.withLock { failure } }

    func run() throws {
        var created: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_HEVC,
            encoderSpecification: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true] as CFDictionary,
            imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil,
            compressionSessionOut: &created)
        guard status == noErr, let session = created else { throw WallpaperError.write("no HEVC encoder, \(status)") }
        defer { VTCompressionSessionInvalidate(session) }

        func set(_ key: CFString, _ value: CFTypeRef) throws {
            let status = VTSessionSetProperty(session, key: key, value: value)
            guard status == noErr else { throw WallpaperError.write("\(key), \(status)") }
        }
        try set(kVTCompressionPropertyKey_ProfileLevel, layered ? kVTProfileLevel_HEVC_Main10_AutoLevel : kVTProfileLevel_HEVC_Main_AutoLevel)
        try set(kVTCompressionPropertyKey_RealTime, kCFBooleanFalse)
        // About 12 Mbit/s for 4K at 30 frames a second.
        try set(kVTCompressionPropertyKey_AverageBitRate, Int(Double(width * height * fps) * 0.05) as CFNumber)
        try set(kVTCompressionPropertyKey_ExpectedFrameRate, fps as CFNumber)
        try set(kVTCompressionPropertyKey_MaxKeyFrameInterval, (fps * 2) as CFNumber)
        try set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanTrue)
        if layered { try set(kVTCompressionPropertyKey_BaseLayerFrameRate, (Double(fps) / 2) as CFNumber) }
        try set(kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2)
        try set(kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2)
        try set(kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        VTCompressionSessionPrepareToEncodeFrames(session)

        // Without settings the encoder's frames go into the file as they are, layers included.
        // The writer wants to know the format before it starts, so the input comes with the first frame.
        var input: AVAssetWriterInput?
        let writer = self.writer
        let write: (CMSampleBuffer) throws -> Void = { frame in
            if input == nil {
                let new = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: CMSampleBufferGetFormatDescription(frame))
                new.expectsMediaDataInRealTime = false
                guard writer.canAdd(new) else { throw WallpaperError.write("can't add the track") }
                writer.add(new)
                guard writer.startWriting() else { throw WallpaperError.write(writer.error?.localizedDescription ?? "can't start") }
                writer.startSession(atSourceTime: .zero)
                input = new
            }
            while input?.isReadyForMoreMediaData == false, writer.status == .writing { usleep(500) }
            guard input?.append(frame) == true else { throw WallpaperError.write(writer.error?.localizedDescription ?? "can't write") }
        }

        guard reader.startReading() else { throw WallpaperError.read(reader.error?.localizedDescription ?? "can't start") }
        let length = CMTime(value: 1, timescale: CMTimeScale(fps))
        while let sample = frames.copyNextSampleBuffer() {
            if let failed { reader.cancelReading(); throw failed }
            guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            if duration > 0 { progress(min(1, time.seconds / duration)) }
            let status = VTCompressionSessionEncodeFrame(session, imageBuffer: pixels, presentationTimeStamp: time, duration: length,
                                                         frameProperties: nil, infoFlagsOut: nil) { [self] status, _, frame in
                guard failed == nil else { return }
                guard status == noErr, let frame else { return fail(WallpaperError.write("encoder, \(status)")) }
                do { try write(frame) } catch { fail(error) }
            }
            guard status == noErr else { reader.cancelReading(); throw WallpaperError.write("encoder, \(status)") }
        }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        if let failed { throw failed }
        if reader.status == .failed { throw WallpaperError.read(reader.error?.localizedDescription ?? "unknown") }
        guard let input else { throw WallpaperError.noVideo }
        input.markAsFinished()
    }
}
