# MacMod's

All of my Mac tools in one menu bar app. One icon, one Settings window, one app to install and update.

| Tool | What it does | Was |
|---|---|---|
| **Dock Minimize** | Click the Dock icon of the app you're already using and its windows minimize. | [MacMin](https://github.com/Tcord360/MacMin) |
| **Screenshots** | Press ⇧⌘S, drag a box, and it's on your clipboard. Insta Snap, freeform, ⌘ for Google Lens / Visual Look Up. | [macscr](https://github.com/Tcord360/macscr) |
| **Desktop Widgets** | Clear Liquid Glass Calendar, Weather, Battery and Control Center widgets on your desktop. | [MacWod](https://github.com/Tcord360/MacWod) |
| **PhotoSync** | Receives photos from the PhotoSync Android app over Wi-Fi and adds them to Photos. | [PhotoSync](https://github.com/Tcord360/PhotoSync) (Mac app) |

## Install

1. Download `MacMods.dmg` from the **Releases** page (tag `latest`), open it and drag **MacMod's** to Applications.
2. Open it the first time with right-click → **Open** (it's not notarized). If macOS still blocks it: System Settings → Privacy & Security → **Open Anyway**, or run `xattr -cr "/Applications/MacMod's.app"`.
3. If the old apps are running, MacMod's offers to quit them. Then delete them from Applications and from System Settings → General → Login Items.
4. Give MacMod's the permissions the tools need (Settings › General lists them):
   - **Accessibility** for Dock Minimize
   - **Screen & System Audio Recording** for Screenshots
   - Photos and Local Network for PhotoSync, Location for the weather widget (macOS asks when needed)

Your settings come along: each tool keeps reading the preferences of the app it used to be (shortcut, widget layout, weather city, inbox folder, sleep sync). PhotoSync keeps its paired phones and history in `~/Library/Application Support/PhotoSync`, so **the Android app keeps working without re-pairing**.

## Use

The wrench icon in the menu bar has a submenu per tool, with its quick actions, its Settings page and a Turn Off/On switch. **Settings…** (⌘,) opens one window with a General page (tools on/off, permissions, open at login, menu bar icon, updates) and a page per tool.

Hid the menu bar icon? Open MacMod's again from Applications or Spotlight to get Settings back.

## Updates

**Check for Updates** (in the menu bar icon, or Settings › General) downloads the newest build from this repository's `latest` release, swaps it in for every tool at once and restarts. Your settings stay where they are, and a backup goes to ~/Library/Application Support/MacMod's/Backups first. (The repository must be public for the in-app updater to reach the release.)

## Build

GitHub Actions builds every push on a macOS 26 runner and publishes `main` as the `latest` release (`.github/workflows/build.yml`). To build locally on a Mac with Xcode 26: `./build.sh`, which writes `build/MacMods.dmg` and `build/MacMods-app.zip`.

```
Sources/
  App/            menu bar icon, Settings window, updater, launch at login
  DockMinimize/   Dock click watcher
  Screenshot/     capture overlay, hotkey, Google Lens chat
  Widgets/        glass widget windows, gallery, models
  PhotoSync/      local network receiver, Photos import, sleep helper
```

Each tool implements the small `ModTool` protocol (`Sources/App/ModTool.swift`): start, stop, a status line, menu items and a Settings page.
