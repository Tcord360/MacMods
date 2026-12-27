# MacMod's

All of my Mac tools in one menu bar app. One icon, one Settings window, one app to install and update.

| Tool | What it does | Was |
|---|---|---|
| **Dock Minimize** | Click the Dock icon of the app you're already using and its windows minimize. | [MacMin](https://github.com/Tcord360/MacMin) |
| **Finder Cut & Paste** | ⌘X on files in Finder and ⌘V in another folder moves them. | new, [Modules/FinderCut](Modules/FinderCut) |
| **Mouse Tools** | A scroll direction for the mouse wheel that's separate from the trackpad's, even scroll steps, and side buttons that go back and forward. | new, [Modules/MouseTools](Modules/MouseTools) |
| **Trackpad Edges** | Slide along an edge of the trackpad for volume, brightness and more, and tap or press areas and corners for apps, shortcuts, media controls or your own code. | new, [Modules/TrackpadEdges](Modules/TrackpadEdges) |
| **Window Switcher** | Hold ⌥ and press Tab to switch between all open windows, with previews. | new, [Modules/WindowSwitcher](Modules/WindowSwitcher) |
| **Live Wallpapers** | Your own videos or pictures as wallpaper, with a different one per display, per desktop and, on macOS 27, on the lock screen. | new, [Modules/LiveWallpapers](Modules/LiveWallpapers) |
| **Mac Colors** | Your own accent, folder and text highlight color, in all of macOS. | new, [Modules/MacColors](Modules/MacColors) |
| **Menu Bar Hider** | Hides the menu bar icons you don't want to see, like Google Drive's. | new, [Modules/MenuBarHider](Modules/MenuBarHider) |
| **Screenshots** | Press ⇧⌘S, drag a box, and it's on your clipboard. Insta Snap, freeform, ⌘ for Google Lens / Visual Look Up. | [macscr](https://github.com/Tcord360/macscr) |
| **Desktop Widgets** | Clear Liquid Glass Calendar, Weather, Battery and Control Center widgets on your desktop. | [MacWod](https://github.com/Tcord360/MacWod) |
| **DroidDrop** | Receives photos from the DroidDrop Android app over Wi-Fi and adds them to Photos, and shares your clipboard with the phone. | [DroidDrop](https://github.com/Tcord360/DroidDrop) (Mac app) |
| **Wi-Fi Switcher** | Joins your home Wi-Fi whenever it's in range, and your phone's hotspot when there's no other Wi-Fi. | new, [MacWifi](https://github.com/Tcord360/MacWifi) |
| **Keep Awake** | Keeps your Mac from going to sleep while it's on. | new, [MacAwake](https://github.com/Tcord360/MacAwake) |
| **Audio Switcher** | Switches the Mac's sound output and input devices from the menu bar. | new, [MacAudio](https://github.com/Tcord360/MacAudio) |

## Install

1. Download `MacMods.dmg` from the **Releases** page (tag `latest`), open it and drag **MacMod's** to Applications.
2. Open it the first time with right-click → **Open** (it's not notarized). If macOS still blocks it: System Settings → Privacy & Security → **Open Anyway**, or run `xattr -cr "/Applications/MacMod's.app"`.
3. If the old apps are running, MacMod's offers to quit them. Then delete them from Applications and from System Settings → General → Login Items.
4. Give MacMod's the permissions the tools need (Settings › General lists them):
   - **Accessibility** for Dock Minimize, Finder Cut & Paste, Mouse Tools, Trackpad Edges and Window Switcher
   - **Screen & System Audio Recording** for Screenshots, and for the previews in Window Switcher
   - Photos and Local Network for DroidDrop, Location for the weather widget and Wi-Fi Switcher (macOS asks when needed)

Your settings come along: each tool keeps reading the preferences of the app it used to be (shortcut, widget layout, weather city, inbox folder, sleep sync). DroidDrop (called PhotoSync, and briefly DropDroid, before) keeps its paired phones and history in `~/Library/Application Support/PhotoSync`, so **the Android app keeps working without re-pairing**.

## Use

The wrench icon in the menu bar has a submenu per tool, with its quick actions, its Settings page and a Turn Off/On switch. **Settings…** (⌘,) opens one window with a General page (tools on/off, permissions, open at login, menu bar icon, updates) and a page per tool.

**Settings › General › Menu Bar Dropdown** sets what the dropdown shows: drag modules into the order you want, and switch off the ones you don't want to see there. **Add Group** makes a submenu with a name of your choice; drag modules into it. A hidden module keeps running; to stop one, turn it off in Settings › Modules.

Hid the menu bar icon? Open MacMod's again from Applications or Spotlight to get Settings back.

### Trackpad Edges

Settings shows your trackpad at its real proportions. Drag a slider, an option slider or a button onto an edge, drag the lines to resize areas, or pull an end of an edge inwards for a new one. **Snap to grid** keeps them even, and **Show my finger** shows where you touch. Each edge can be divided into areas (8 at the top and bottom, 4 on the sides), and every area can have one action for a slide and others for a tap, a double tap, a triple tap or a pattern of short and long taps. **Media Controls** sets up a whole edge: previous and next at the ends, and the play bar between them. **Option slider** opens a popup with your own options at the bottom of the screen when you hold or slide in an area; let go on an option to use it, or move your finger out of the area to cancel. **Paste something you copied** works the same way with the last 8 things you copied; they're only kept in memory. **Fill in a login** types a login that you added yourself, for apps where Apple Passwords can't: the passwords are encrypted with a key in the Secure Enclave that needs Touch ID, and are only typed in a password field. Every other slide shows what it's doing, like the tab or desktop you land on. The popups also show over apps in full screen, which you can turn off. An area only reacts to a finger that lands in it, or if you like only on the very edge of the trackpad, partly over the metal border, not while you're dragging something, and slides can stop when your finger leaves the area. The pointer stays where it is while you slide or draw a shape. The play bar moves the song or video along while you slide, and its popup can stay away in the app that's playing. What's selected can have the color of its area or one of its own. Popups come from the module itself, at the bottom of the screen; for volume and brightness you can choose macOS's own instead, which macOS puts where it always does.

Only a single finger that starts inside an area counts, and a slider starts after 3 mm along the edge, so pointing, scrolling and clicking keep working (`EdgeRecognizer.swift`). While you slide, the pointer stays where it was.

**Draw a shape** with one finger while you hold a key (⌥, unless you choose another) for an action: a circle, a check mark, an arrow and so on, or one you drew yourself (`Shapes.swift`).

**Your own code** can be zsh, AppleScript or JavaScript. For a slide it runs once per step, with `DIRECTION` (`up` or `down`) and `STEPS` in its environment. It only runs as you saved it in Settings.

macOS has no public way to read the trackpad outside an app's own windows, or to set the display's and keyboard's brightness, so this uses the private frameworks MultitouchSupport, DisplayServices and CoreBrightness. A macOS update can end that.

### Live Wallpapers

Click a wallpaper and choose Desktop, Lock Screen or Both. Videos on the desktop pause when windows cover them, when the screen is off, in Low Power Mode, when the Mac gets hot and, on battery, below a level you set (20% to start with). Each video gets a light copy (HEVC, no larger than your biggest screen) that the desktop plays. It has 30 frames a second, or as many as you set, up to the video's own.

The lock screen works differently, because apps can't draw there. On macOS 27, MacMod's adds the video to a copy of the catalog of macOS's own moving wallpapers, in your Library folder, and chooses it as your wallpaper there. If macOS doesn't take that, you choose it once in System Settings › Wallpaper. macOS then plays it by itself, at the frame rate you set. No system files change, but Apple doesn't document it, so a macOS update can end it. The method and the video conversion come from [Loomwall](https://github.com/vasuag09/Loomwall) (MIT).

### Mac Colors

Highlighted text and, on macOS 26 and later, folders can have any color. The accent color can't: apps have those colors built in. Besides the 8 in System Settings there are 9 that came with colored iMacs and the MacBook Neo, which any Mac can show (3 of them need macOS 26.3.1), and your own color becomes the closest one. Apps that are open show those 9 after you reopen them, and the closest of the 8 until then.

Under **Advanced**, **Window buttons** gives the red, yellow and green buttons any color, also with Graphite. macOS has no setting for that, so MacMod's draws over the buttons of the window you're working in (the others are gray anyway). That needs Accessibility, only works while MacMod's is open and can lag a little while you drag a window. Toggles and sliders have no color of their own in macOS; they follow the accent color.

The colors are macOS's own settings, so they stay when MacMod's quits. Turning the tool off brings back the ones from before, and a color you change in System Settings wins. 
**MacMod's** on the same page is the color of what's selected in MacMod's itself: your Mac's accent color, a ready-made one or your own. macOS draws the menu, switches and buttons, and only has 8 colors for them, so another color gives those the closest one. It also stays when the tool is off. A module reads the exact color from `ModColor` in `Sources/Shared/PluginInterface.swift`.

Apple doesn't document the settings for the 9 extra accent colors, nor how folders are redrawn (`SLSIconAppearanceConfiguration`), so a macOS update can end them.

### Menu Bar Hider

Settings lists every app that has had an icon in the menu bar. Switch one on to hide its icon; the app keeps running. **Show Hidden Icons** in MacMod's menu brings them back until you choose it again.

It needs macOS 26 or later, and once access to the file where macOS keeps these switches. They're the same ones as System Settings › Menu Bar › Allow in the Menu Bar, so hidden icons stay hidden when MacMod's quits, and turning the tool off brings back the ones you hid here. Apple doesn't document the list, so a macOS update can end this. The method comes from [Barback](https://github.com/kaia-swiss/barback) (MIT).

## Updates

**Check for Updates** (in the menu bar icon, or Settings › General) checks MacMod's and every tool separately and installs only what changed, then restarts. Your settings stay where they are, and a backup goes to `~/Library/Application Support/MacMod's/Backups` first.

Click an update in Settings › General to see what's new in it. The popup lists the commits on `main` between your build and the new one, so a commit's (or squashed pull request's) title is what people read there. Titles that start with "Add" or "New" are listed as new features, and build, test and temporary commits are left out (`Sources/App/ReleaseNotes.swift`).

Each tool is a plug-in (`<Name>.macmod`) built and published by its own app's repository, or from the `Modules` folder here:

| Tool | Published by | Release |
|---|---|---|
| Dock Minimize | [MacMin](https://github.com/Tcord360/MacMin) | `macmod` |
| Finder Cut & Paste | this repository | `macmod-findercut` |
| Mouse Tools | this repository | `macmod-mouse` |
| Trackpad Edges | this repository | `macmod-trackpad` |
| Window Switcher | this repository | `macmod-windowswitcher` |
| Live Wallpapers | this repository | `macmod-wallpaper` |
| Mac Colors | this repository | `macmod-colors` |
| Menu Bar Hider | this repository | `macmod-menubar` |
| Screenshots | [macscr](https://github.com/Tcord360/macscr) | `macmod` |
| Desktop Widgets | [MacWod](https://github.com/Tcord360/MacWod) | `macmod` |
| DroidDrop | [DroidDrop](https://github.com/Tcord360/DroidDrop) | `macmod` |
| Wi-Fi Switcher | [MacWifi](https://github.com/Tcord360/MacWifi) | `macmod` |
| Keep Awake | [MacAwake](https://github.com/Tcord360/MacAwake) | `macmod` |
| Audio Switcher | [MacAudio](https://github.com/Tcord360/MacAudio) | `macmod` |

So a push to macscr's `main` publishes a new Screenshots plug-in, and MacMod's update button installs just that, without a new MacMod's. MacMod's itself comes from this repository's `latest` release. Downloaded plug-ins live in `~/Library/Application Support/MacMod's/Modules`; the app also carries the newest ones from when it was built.

## Build

GitHub Actions builds every push on a macOS runner and publishes `main` as the `latest` release (`.github/workflows/build.yml`). To build locally: `./build.sh`, which writes `build/MacMods.dmg` and `build/MacMods-app.zip`.

```
Sources/
  App/      menu bar icon, Settings window, plug-in loader, updater, launch at login
  Shared/   PluginInterface.swift: the contract between MacMod's and the plug-ins
Tests/      tests of the app itself, run on GitHub's Mac
Modules/    tools that live in this repository, one folder each
  Shared/   code they have in common
  testing/  tests that press real keys and move real files and windows, on GitHub's Mac
```

A tool in `Modules` is its Swift files plus a `module.conf`. `Modules/build_module.sh <folder>` builds one. On `main`, `.github/workflows/modules.yml` tests them and publishes each one that changed to its own release.

Each app repository has a `macmod/` folder with a small adapter (its `MacModPlugin` class) and `build_module.sh`, which compiles the app's own sources plus that adapter and the current `PluginInterface.swift` from this repository into a plug-in. Change `PluginInterface.swift` only together with `MacModAPI.version`; MacMod's ignores plug-ins built for another version.
