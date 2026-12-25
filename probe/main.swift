import AppKit
import SwiftUI
import ObjectiveC

setvbuf(stdout, nil, _IOLBF, 0)
let mode = CommandLine.arguments[1], out = CommandLine.arguments[2]
let custom = NSColor(srgbRed: 0.10, green: 0.62, blue: 0.35, alpha: 1)

extension NSColor {
    @objc class func mmAccent() -> NSColor { custom }
}
func swizzle(_ names: [String]) {
    for n in names {
        guard let a = class_getClassMethod(NSColor.self, NSSelectorFromString(n)),
              let b = class_getClassMethod(NSColor.self, #selector(NSColor.mmAccent)) else { print("no", n); continue }
        method_setImplementation(a, method_getImplementation(b))
    }
}
if mode.contains("swizzle") { swizzle(["controlAccentColor", "selectedContentBackgroundColor", "selectedMenuItemColor", "alternateSelectedControlColor", "keyboardFocusIndicatorColor"]) }

struct Demo: View {
    @State var on = true
    @State var pick = 1
    @State var value = 0.6
    @State var row: Int? = 1
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("accent").foregroundStyle(Color.accentColor).font(.title)
            HStack { Toggle("switch", isOn: $on).toggleStyle(.switch); Toggle("check", isOn: $on).toggleStyle(.checkbox) }
            HStack { Button("Prominent") {}.buttonStyle(.borderedProminent); Button("Default") {}.keyboardShortcut(.defaultAction) }
            Picker("seg", selection: $pick) { Text("One").tag(1); Text("Two").tag(2) }.pickerStyle(.segmented)
            Picker("radio", selection: $pick) { Text("One").tag(1); Text("Two").tag(2) }.pickerStyle(.radioGroup)
            Picker("popup", selection: $pick) { Text("One").tag(1); Text("Two").tag(2) }
            Slider(value: $value)
            ProgressView(value: value)
            List(selection: $row) { ForEach(0..<3) { Text("Row \($0)").tag($0) } }.frame(height: 90)
        }.padding().frame(width: 330)
    }
}

final class D: NSObject, NSApplicationDelegate {
    var win: NSWindow!
    let popup = NSMenu()
    func shot(_ n: String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-R", "80,80,900,560", "\(out)/\(mode)-\(n).png"]; try? p.run(); p.waitUntilExit()
    }
    func applicationDidFinishLaunching(_ n: Notification) {
        let v = mode.contains("tint") ? AnyView(Demo().tint(Color(nsColor: custom))) : AnyView(Demo())
        win = NSWindow(contentViewController: NSHostingController(rootView: v))
        win.setFrameTopLeftPoint(NSPoint(x: 100, y: NSScreen.main!.frame.height - 100))
        NSApp.activate(ignoringOtherApps: true); win.makeKeyAndOrderFront(nil)
        for i in 0..<5 {
            let it = NSMenuItem(title: "Item number \(i)", action: #selector(noop), keyEquivalent: i == 2 ? "k" : ""); it.target = self
            it.image = NSImage(systemSymbolName: "scissors", accessibilityDescription: nil)
            if i == 3 { let s = NSMenu(); s.addItem(withTitle: "Sub", action: #selector(noop), keyEquivalent: "").target = self; it.submenu = s }
            popup.addItem(it)
        }
        let live = mode.contains("live") ? 2.0 : 0
        if mode.contains("late") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            swizzle(["controlAccentColor", "selectedContentBackgroundColor", "selectedMenuItemColor", "alternateSelectedControlColor", "keyboardFocusIndicatorColor"])
            NotificationCenter.default.post(name: NSColor.systemColorsDidChangeNotification, object: nil)
        } }
        if live > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            UserDefaults.standard.set(6, forKey: "AppleAccentColor")
            UserDefaults.standard.set("1.000000 0.749020 0.823529 Pink", forKey: "AppleHighlightColor")
            for n in ["AppleColorPreferencesChangedNotification", "AppleAquaColorVariantChanged"] {
                DistributedNotificationCenter.default().postNotificationName(.init(n), object: nil, userInfo: nil, deliverImmediately: true)
            }
        } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2 + live) {
            print(mode, "accent", NSColor.controlAccentColor.usingColorSpace(.sRGB) as Any, "sel", NSColor.selectedContentBackgroundColor.usingColorSpace(.sRGB) as Any)
            self.shot("window")
            let t = Timer(timeInterval: 0.8, repeats: false) { _ in
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: 560, y: 190), mouseButton: .left)?.post(tap: .cghidEventTap)
            }
            let t1 = Timer(timeInterval: 1.0, repeats: false) { _ in
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: 562, y: 192), mouseButton: .left)?.post(tap: .cghidEventTap)
            }
            let t2 = Timer(timeInterval: 2.2, repeats: false) { _ in
                self.shot("menu")
                func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
                for w in NSApp.windows where w !== self.win {
                    for v in all(w.contentView?.superview ?? w.contentView!) {
                        let n = String(describing: type(of: v))
                        guard n.contains("Background") || v is NSVisualEffectView || n.contains("Glass") else { continue }
                        var c: AnyClass? = type(of: v); var chain = ""
                        while let k = c, k != NSView.self { chain += NSStringFromClass(k) + " < "
                            if n.contains("Background") {
                                var cnt: UInt32 = 0
                                if let m = class_copyMethodList(k, &cnt) { print("METHODS", k, (0..<Int(cnt)).map { NSStringFromSelector(method_getName(m[$0])) }) }
                                if let m = class_copyIvarList(k, &cnt) { print("IVARS", k, (0..<Int(cnt)).map { String(cString: ivar_getName(m[$0])!) }) }
                            }
                            c = class_getSuperclass(k) }
                        print("VIEW", chain, v.frame, "layer", v.layer.map { String(describing: $0) } ?? "-", "sub", v.layer?.sublayers?.count ?? 0, "bg", v.layer?.backgroundColor as Any, "contents", v.layer?.contents as Any)
                        if let e = v as? NSVisualEffectView { print("  material", e.material.rawValue, "emph", e.isEmphasized) }
                    }
                }
                if mode.contains("fill") {
                    for w in NSApp.windows where w !== self.win {
                        for v in all(w.contentView?.superview ?? w.contentView!) {
                            let sel = String(describing: type(of: v)) == "NSRootMenuWindowBackgroundView" || (v as? NSVisualEffectView)?.material == .selection
                            guard sel else { continue }
                            let o = NSView(frame: v.bounds); o.wantsLayer = true; o.layer?.backgroundColor = custom.cgColor; o.layer?.cornerRadius = 6; o.autoresizingMask = [.width, .height]
                            v.addSubview(o)
                        }
                    }
                    CATransaction.flush(); RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.2))
                    self.shot("menufill")
                }
                for w in NSApp.windows where w !== self.win {
                    print("WINDOW", type(of: w), w.frame)
                    if mode == "plain", let c = w.contentView?.superview ?? w.contentView, let s = c.perform(NSSelectorFromString("_subtreeDescription"))?.takeUnretainedValue() { print(s) }
                }
                exit(0)
            }
            for x in [t, t1, t2] { RunLoop.main.add(x, forMode: .common) }
            self.popup.popUp(positioning: nil, at: NSPoint(x: 500, y: NSScreen.main!.frame.height - 130), in: nil)
        }
    }
    @objc func noop() {}
}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let d = D(); app.delegate = d
app.run()
