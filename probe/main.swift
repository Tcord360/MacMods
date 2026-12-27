// Temporary: which popup windows show over an app that's in full screen?
import AppKit

setvbuf(stdout, nil, _IOLBF, 0)
let app = NSApplication.shared

func wait(_ seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if let event = app.nextEvent(matching: .any, until: Date().addingTimeInterval(0.02), inMode: .default, dequeue: true) { app.sendEvent(event) }
    }
}

if CommandLine.arguments.count > 1 {   // the app in full screen
    app.setActivationPolicy(.regular)
    let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 600, height: 400), styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
    window.backgroundColor = .red
    window.collectionBehavior = [.fullScreenPrimary]
    app.finishLaunching()
    window.makeKeyAndOrderFront(nil)
    app.activate(ignoringOtherApps: true)
    wait(1)
    window.toggleFullScreen(nil)
    wait(600)
    exit(0)
}

final class Panel: NSPanel {
    init(_ level: NSWindow.Level, _ behavior: NSWindow.CollectionBehavior) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 80), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        collectionBehavior = behavior
        backgroundColor = .green
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
    }
    override var canBecomeKey: Bool { false }
}

func shot() -> NSBitmapImageRep? {
    let path = NSTemporaryDirectory() + "probe.png"
    let capture = Process()
    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    capture.arguments = ["-x", "-m", path]
    try? capture.run()
    capture.waitUntilExit()
    return (try? Data(contentsOf: URL(fileURLWithPath: path))).flatMap(NSBitmapImageRep.init(data:))
}
func color(_ rep: NSBitmapImageRep?, _ x: Double, _ fromTop: Double) -> String {
    guard let rep, let c = rep.colorAt(x: Int(x * Double(rep.pixelsWide) / NSScreen.screens[0].frame.width),
                                        y: Int(fromTop * Double(rep.pixelsHigh) / NSScreen.screens[0].frame.height))?.usingColorSpace(.sRGB) else { return "?" }
    if c.greenComponent > 0.6 && c.redComponent < 0.5 { return "green" }
    if c.redComponent > 0.6 && c.greenComponent < 0.5 { return "red" }
    return "other"
}

let base: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
let variants: [(String, NSWindow.Level, NSWindow.CollectionBehavior)] = [
    ("now: popUpMenu stationary", .popUpMenu, base.union(.stationary)),
    ("popUpMenu transient", .popUpMenu, base.union(.transient)),
    ("popUpMenu plain", .popUpMenu, base),
    ("screenSaver stationary", .screenSaver, base.union(.stationary)),
    ("screenSaver plain", .screenSaver, base),
]

app.setActivationPolicy(.accessory)
app.finishLaunching()
let screen = NSScreen.screens[0]
let spot = NSRect(x: screen.frame.midX - 100, y: 60, width: 200, height: 80)
func test(_ panel: Panel) -> String {
    panel.setFrame(spot, display: true)
    panel.orderFrontRegardless()
    wait(1)
    let seen = color(shot(), spot.midX, screen.frame.height - spot.midY)
    let listed = (CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? [])
        .contains { $0[kCGWindowNumber as String] as? Int == panel.windowNumber }
    panel.orderOut(nil)
    wait(0.5)
    return "screen=\(seen) listed=\(listed)"
}

// Made and shown before there is a full screen, as the tool's popups are.
let early = variants.map { Panel($0.1, $0.2) }
for (index, panel) in early.enumerated() { print("desktop  | \(variants[index].0) | \(test(panel))") }

let full = Process()
full.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
full.arguments = ["full"]
try! full.run()
wait(6)
print("top of the screen in full screen: \(color(shot(), 300, 8))")

for policy in [NSApplication.ActivationPolicy.accessory, .regular, .accessory] {
    app.setActivationPolicy(policy)
    wait(1)
    let name = policy == .accessory ? "menu bar app" : "with a Dock icon"
    for (index, variant) in variants.enumerated() {
        print("\(name) | \(variant.0) | made before: \(test(early[index])) | made now: \(test(Panel(variant.1, variant.2)))")
    }
    print("top of the screen: \(color(shot(), 300, 8))")
}
full.terminate()
