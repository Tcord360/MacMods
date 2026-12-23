// Finds and loads the tool plug-ins.
//
// A plug-in can be in two places: built into the app (MacMod's.app/Contents/PlugIns) or
// downloaded by the update button (~/Library/Application Support/MacMod's/Modules). For each
// tool the newest compatible copy wins.

import AppKit

/// A loaded tool and where it came from.
@MainActor
struct LoadedModule {
    let plugin: MacModPlugin
    let bundle: Bundle
    var build: Int { Int(bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }
    var version: String { bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
}

@MainActor
enum ModuleLoader {
    /// Where the update button puts downloaded plug-ins.
    static var downloadedDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("MacMod's/Modules", isDirectory: true)
    }

    static var builtInDir: URL? { Bundle.main.builtInPlugInsURL }

    /// Every plug-in bundle on disk that this MacMod's can load, by tool id, newest first.
    static func candidates() -> [String: [Bundle]] {
        var found: [String: [Bundle]] = [:]
        let fm = FileManager.default
        for dir in [builtInDir, downloadedDir].compactMap({ $0 }) {
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for url in items where url.pathExtension == "macmod" {
                guard let bundle = Bundle(url: url),
                      let id = bundle.object(forInfoDictionaryKey: MacModAPI.toolIDKey) as? String,
                      ModuleSource.source(id) != nil, // Clipboard Sync, which became part of DroidDrop, may still be here
                      (bundle.object(forInfoDictionaryKey: MacModAPI.infoKey) as? Int) == MacModAPI.version
                else { continue }
                found[id, default: []].append(bundle)
            }
        }
        func build(_ b: Bundle) -> Int { Int(b.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }
        return found.mapValues { $0.sorted { build($0) > build($1) } }
    }

    /// Loads the newest copy of each tool. If the newest copy won't load, tries the next one.
    static func loadAll(host: MacModHost) -> [String: LoadedModule] {
        var loaded: [String: LoadedModule] = [:]
        for (id, bundles) in candidates() {
            for bundle in bundles {
                if let plugin = load(bundle, host: host) {
                    loaded[id] = LoadedModule(plugin: plugin, bundle: bundle)
                    break
                }
            }
        }
        return loaded
    }

    private static func load(_ bundle: Bundle, host: MacModHost) -> MacModPlugin? {
        do {
            try bundle.loadAndReturnError()
        } catch {
            NSLog("MacMod's: couldn't load \(bundle.bundlePath): \(error)")
            return nil
        }
        guard let cls = bundle.principalClass as? NSObject.Type else {
            NSLog("MacMod's: \(bundle.bundlePath) has no principal class")
            return nil
        }
        let object = cls.init()
        let plugin: MacModPlugin
        if let p = object as? MacModPlugin {
            plugin = p
        } else if object.responds(to: #selector(MacModPlugin.attach(host:))),
                  object.responds(to: #selector(MacModPlugin.makeSettingsController)) {
            // Same contract, declared in another binary: talk to it through the Objective-C runtime.
            plugin = unsafeBitCast(object, to: MacModPlugin.self)
        } else {
            NSLog("MacMod's: \(bundle.bundlePath) isn't a MacMod's plug-in")
            return nil
        }
        plugin.attach(host: host)
        return plugin
    }
}
