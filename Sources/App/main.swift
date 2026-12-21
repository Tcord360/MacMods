// MacMod's: one menu bar app with all of Tcord360's Mac tools built in.

import Cocoa

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let controller = AppController.shared
    app.delegate = controller
    app.setActivationPolicy(.accessory)   // menu bar only, no Dock icon
    withExtendedLifetime(controller) {
        app.run()
    }
}
