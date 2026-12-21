# MacMod's

All of my Mac tools in one menu bar app. One icon, one Settings window, one app to install and update.

| Tool | What it does | Was |
|---|---|---|
| **Dock Minimize** | Click the Dock icon of the app you're already using and its windows minimize. | [MacMin](https://github.com/Tcord360/MacMin) |
| **Screenshots** | Press ⇧⌘S, drag a box, and it's on your clipboard. Insta Snap, freeform, ⌘ for Google Lens / Visual Look Up. | [macscr](https://github.com/Tcord360/macscr) |
| **Desktop Widgets** | Clear Liquid Glass Calendar, Weather, Battery and Control Center widgets on your desktop. | [MacWod](https://github.com/Tcord360/MacWod) |
| **DroidDrop** | Receives photos from the DroidDrop Android app over Wi-Fi and adds them to Photos. | [PhotoSync](https://github.com/Tcord360/PhotoSync) (Mac app) |
| **Wi-Fi Switcher** | Joins your home Wi-Fi whenever it's in range, and your phone's hotspot when there's no other Wi-Fi. | new, [MacWifi](https://github.com/Tcord360/MacWifi) |
| **Keep Awake** | Keeps your Mac from going to sleep while it's on. | new, [MacAwake](https://github.com/Tcord360/MacAwake) |
| **Audio Switcher** | Switches the Mac's sound output and input devices from the menu bar. | new, [MacAudio](https://github.com/Tcord360/MacAudio) |
| **Clipboard Sync** | Copy on your Mac and paste on your Android phone, and the other way around. Uses the DroidDrop app on the phone. | new, [MacClip](https://github.com/Tcord360/MacClip) |

## Install

1. Download `MacMods.dmg` from the **Releases** page (tag `latest`), open it and drag **MacMod's** to Applications.
2. Open it the first time with right-click → **Open** (it's not notarized). If macOS still blocks it: System Settings → Privacy & Security → **Open Anyway**, or run `xattr -cr "/Applications/MacMod's.app"`.
3. If the old apps are running, MacMod's offers to quit them. Then delete them from Applications and from System Settings → General → Login Items.
4. Give MacMod's the permissions the tools need (Settings › General lists them):
   - **Accessibility** for Dock Minimize
   - **Screen & System Audio Recording** for Screenshots
   - Photos and Local Network for DroidDrop, Location for the weather widget and Wi-Fi Switcher (macOS asks when needed)

Your settings come along: each tool keeps reading the preferences of the app it used to be (shortcut, widget layout, weather city, inbox folder, sleep sync). DroidDrop (called PhotoSync before) keeps its paired phones and history in `~/Library/Application Support/PhotoSync`, so **the Android app keeps working without re-pairing**.

## Use

The wrench icon in the menu bar has a submenu per tool, with its quick actions, its Settings page and a Turn Off/On switch. **Settings…** (⌘,) opens one window with a General page (tools on/off, permissions, open at login, menu bar icon, updates) and a page per tool.

Hid the menu bar icon? Open MacMod's again from Applications or Spotlight to get Settings back.

## Updates

**Check for Updates** (in the menu bar icon, or Settings › General) checks MacMod's and every tool separately and installs only what changed, then restarts. Your settings stay where they are, and a backup goes to `~/Library/Application Support/MacMod's/Backups` first.

Each tool is a plug-in (`<Name>.macmod`) built and published by its own app's repository:

| Tool | Published by | Release |
|---|---|---|
| Dock Minimize | [MacMin](https://github.com/Tcord360/MacMin) | `macmod` |
| Screenshots | [macscr](https://github.com/Tcord360/macscr) | `macmod` |
| Desktop Widgets | [MacWod](https://github.com/Tcord360/MacWod) | `macmod` |
| DroidDrop | [PhotoSync](https://github.com/Tcord360/PhotoSync) | `macmod` |
| Wi-Fi Switcher | [MacWifi](https://github.com/Tcord360/MacWifi) | `macmod` |
| Keep Awake | [MacAwake](https://github.com/Tcord360/MacAwake) | `macmod` |
| Audio Switcher | [MacAudio](https://github.com/Tcord360/MacAudio) | `macmod` |
| Clipboard Sync | [MacClip](https://github.com/Tcord360/MacClip) | `macmod` |

So a push to macscr's `main` publishes a new Screenshots plug-in, and MacMod's update button installs just that, without a new MacMod's. MacMod's itself comes from this repository's `latest` release. Downloaded plug-ins live in `~/Library/Application Support/MacMod's/Modules`; the app also carries the newest ones from when it was built.

## Build

GitHub Actions builds every push on a macOS runner and publishes `main` as the `latest` release (`.github/workflows/build.yml`). To build locally: `./build.sh`, which writes `build/MacMods.dmg` and `build/MacMods-app.zip`.

```
Sources/
  App/      menu bar icon, Settings window, plug-in loader, updater, launch at login
  Shared/   PluginInterface.swift: the contract between MacMod's and the plug-ins
```

Each app repository has a `macmod/` folder with a small adapter (its `MacModPlugin` class) and `build_module.sh`, which compiles the app's own sources plus that adapter and the current `PluginInterface.swift` from this repository into a plug-in. Change `PluginInterface.swift` only together with `MacModAPI.version`; MacMod's ignores plug-ins built for another version.
