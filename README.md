# Snug

**Snug hides the menu bar icons you don't need to see.**

Hold **⌘ Cmd** and drag an icon to the left of the Snug circle, and it's hidden. Click the circle to bring every icon back, and click it again to tuck them away. While they're hidden, the filled circle shows how many there are, and a right-click lists them so you can open any one without unhiding the rest.

Snug is free and open source (MIT). It lives only in the menu bar: no Dock icon, no accounts, nothing to configure beyond where you drag your icons.

## Features

- **Hide icons by dragging** — ⌘-drag an icon left of the circle to hide it, or right of the circle to keep it visible
- **One-click toggle** — click the circle to show or hide the hidden section
- **Hidden-count badge** — the filled circle shows how many icons are hidden
- **Right-click menu** — see the hidden apps with their icons and open their menus directly
- **Auto-collapse** — optionally hide the icons again after 5 seconds, 10 seconds, 30 seconds or 1 minute
- **Launch at login**, and automatic updates via Sparkle from GitHub Releases

## Install

Download the latest DMG from [GitHub Releases](https://github.com/Studio-Knowhere-Team/Snug/releases), open it, and drag Snug to your **Applications** folder. On macOS 27, Snug must run from `/Applications` (see below).

## Requirements

- macOS 14 Sonoma or later
- Accessibility access — **required on macOS 27**; optional on earlier versions, where it adds the names of hidden icons to the right-click menu

## Using Snug

The model is the same on every macOS version: the Snug circle is the boundary, and everything to its left is the hidden section. Snug shows the instructions for your macOS version in its onboarding and in Settings.

### macOS 27 (Golden Gate) and later

1. Grant Accessibility access when asked. macOS 27 draws the menu bar as a single surface, and Accessibility is the only way for Snug to see which icons are in it
2. Hold ⌘ and drag an icon to the left of the circle to hide it. This works whether Snug is open or closed
3. Click the circle to open Snug (hidden icons return) or close it (they disappear again)
4. Right-click the circle to see hidden apps and open their menus, or to reach Settings
5. To keep an icon visible, open Snug, ⌘-drag the icon to the right of the circle, and close Snug again

Things to know on macOS 27:

- Hiding is per app. An app with several icons hides and shows them together, and the right-click menu lists one row per app
- An app that launches while Snug is closed starts hidden. Open Snug and drag it right of the circle to keep it visible
- While Snug is closed, clicking the clock does not open Notification Center. This is a limitation of the macOS 27 mechanism
- The camera and microphone indicator that macOS shows during a FaceTime or other call is also hidden while Snug is closed, wherever it sits. It is drawn by macOS itself, and the hiding mechanism has no way to exempt it. It reappears as soon as you open Snug
- If you show Focus in the menu bar, macOS hides it while Snug is closed and brings it back just after Snug opens, which shifts any icons to its left. Hold ⌘ and drag Focus to the far left of your menu bar icons so nothing moves
- Apps that aren't in /Applications, such as an app you're running from Xcode, stay hidden while Snug is closed, whichever side of the circle they're on. Snug counts them as hidden and marks them in the right-click menu
- Snug itself must run from the main Applications folder (/Applications), not the Applications folder in your home folder. Anywhere else, macOS hides Snug's own circle along with everything else

### macOS 26 and earlier

1. Hold ⌘ and drag icons to the left of the open circle separator to hide them
2. Click the Snug icon to toggle: the circle splits open or closes shut
3. When closed, the filled circle shows the count of hidden items
4. Right-click the icon to see hidden items, open their menus, and reach Settings

## Building from source

The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) and is not checked in.

```bash
brew install xcodegen
xcodegen generate
open Snug.xcodeproj
```

Run the tests with:

```bash
xcodebuild test -scheme Snug -destination 'platform=macOS'
```

Building needs Xcode 27 (the macOS 27 SDK); the app itself runs on macOS 14 and later. On macOS 27, a debug build must be copied to `/Applications` before it can hide anything (see above).

## License

[MIT](LICENSE). Copyright (c) 2025-2026 Studio Knowhere Ltd.
