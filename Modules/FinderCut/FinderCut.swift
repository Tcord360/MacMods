// Finder Cut & Paste: ⌘X in Finder cuts the selected files and ⌘V moves them.
//
// Finder can already move files with ⌘C and then ⌥⌘V, but ⌘X does nothing for files. So ⌘X is
// passed on to Finder as ⌘C, and the next ⌘V as ⌥⌘V, as long as the clipboard still holds what
// was cut. Finder does the moving itself: its progress window, its questions about files with the
// same name and ⌘Z all work as usual. Typing (renaming, searching) is left alone.

import AppKit
import SwiftUI

@MainActor
final class FinderCut: ObservableObject {
    static let store = UserDefaults(suiteName: "com.tcord360.macmods.findercut") ?? .standard

    /// How many files are cut and waiting to be pasted.
    @Published private(set) var cutCount = 0
    @Published var showNote: Bool = FinderCut.store.object(forKey: "showNote") as? Bool ?? true {
        didSet { Self.store.set(showNote, forKey: "showNote") }
    }

    private let pasteboard = NSPasteboard.general
    private let note = CutNote()
    /// The clipboard's change count just before ⌘X, while waiting for Finder to fill it.
    private var countBeforeCut: Int?
    /// The clipboard's change count that belongs to the cut files.
    private var cutChange: Int?
    /// True from a ⌘V that moved files until the key is pressed anew, so holding it down doesn't
    /// paste again.
    private var movedWithThisPress = false
    private lazy var tap = EventTap([.keyDown]) { [weak self] _, event in
        MainActor.assumeIsolated { self == nil ? event : self!.handle(event) }
    }

    func start() { tap.start() }

    func stop() {
        tap.stop()
        forget()
    }

    var isRunning: Bool { tap.isRunning }

    // MARK: Keys

    private func handle(_ event: CGEvent) -> CGEvent? {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier == "com.apple.finder" else { return event }
        let flags = event.flags.intersection(Keys.modifiers)

        if flags.isEmpty, event.getIntegerValueField(.keyboardEventKeycode) == 53 {  // Escape
            forget()
            return event
        }
        guard flags == .maskCommand, let key = Keys.character(of: event), key == "x" || key == "v",
              !AX.isTyping(in: front.processIdentifier) else { return event }
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0

        if key == "x" {
            if isRepeat { return nil }
            forget()
            countBeforeCut = pasteboard.changeCount
            event.setIntegerValueField(.keyboardEventKeycode, value: Int64(Keys.code(for: "c") ?? 8))
            let c = Array("c".utf16)
            event.keyboardSetUnicodeString(stringLength: c.count, unicodeString: c)
            waitForCopy(tries: 30)
            return event
        }

        if isRepeat, movedWithThisPress { return nil }
        movedWithThisPress = false
        noticeCopy()
        guard let cutChange, cutChange == pasteboard.changeCount else {
            forget()   // something else was copied since
            return event
        }
        forget()
        movedWithThisPress = true
        event.flags.insert(.maskAlternate)
        return event
    }

    // MARK: What's cut

    /// Finder fills the clipboard a moment after the key press.
    private func waitForCopy(tries: Int) {
        guard tries > 0, countBeforeCut != nil else {
            countBeforeCut = nil
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self, self.countBeforeCut != nil else { return }
            self.noticeCopy()
            self.waitForCopy(tries: tries - 1)
        }
    }

    private func noticeCopy() {
        guard let before = countBeforeCut, pasteboard.changeCount != before else { return }
        let files = pasteboard.pasteboardItems?.filter { $0.types.contains(.fileURL) }.count ?? 0
        guard files > 0 else { return }   // cleared, but not filled yet
        countBeforeCut = nil
        cutChange = pasteboard.changeCount
        cutCount = files
        if showNote { note.show(files) }
    }

    private func forget() {
        countBeforeCut = nil
        cutChange = nil
        if cutCount != 0 { cutCount = 0 }
        note.hide()
    }

    var statusText: String {
        if !EventTap.isAllowed { return "Needs Accessibility" }
        // The clipboard may have been used for something else in the meantime.
        guard cutCount > 0, cutChange == pasteboard.changeCount else { return "Active" }
        return cutCount == 1 ? "1 item cut" : "\(cutCount) items cut"
    }
}

/// The short "2 items cut" note at the bottom of the screen.
@MainActor
private final class CutNote {
    private var panel: OverlayPanel?
    private var hideTimer: Timer?

    func show(_ count: Int) {
        hide()
        guard let screen = OverlayPanel.currentScreen else { return }
        let host = NSHostingView(rootView: CutNoteView(count: count))
        let size = host.fittingSize
        let panel = OverlayPanel()
        panel.ignoresMouseEvents = true
        panel.contentView = host
        panel.setFrame(NSRect(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + 48,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        self.panel = panel
        let timer = Timer(timeInterval: 2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    func hide() {
        hideTimer?.invalidate()
        hideTimer = nil
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct CutNoteView: View {
    let count: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "scissors").font(.title3)
            Text(count == 1 ? "1 item cut" : "\(count) items cut").font(.headline)
            Text("⌘V moves \(count == 1 ? "it" : "them")").foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .modifier(GlassCard())
        .fixedSize()
    }
}
