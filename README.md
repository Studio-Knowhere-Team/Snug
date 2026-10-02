# Snug

A lightweight macOS utility to hide and organize your menu bar icons.

## Features

- **Hide menu bar icons** — Click to collapse third-party status items to the left of the Snug circle
- **Auto-collapse** — Optionally hide items after a configurable delay (5s, 10s, 30s, 1min)
- **Right-click menu** — See names and icons of hidden items, click to activate them
- **Multi-monitor support** — Works across multiple displays, including ultrawide setups
- **First-launch onboarding** — Guided setup with Accessibility permission request
- **Auto-updates** — Sparkle-powered updates delivered via GitHub Releases

## Installation

Download the latest DMG from [GitHub Releases](https://github.com/Studio-Knowhere-Team/Snug/releases), open it, and drag Snug to your Applications folder.

## Requirements

- macOS 14.0 (Sonoma) or later
- Accessibility permission — **required on macOS 27**; optional on earlier versions (enables hidden item names in the right-click menu)

## How to Use

Snug shows the instructions for your macOS version in its onboarding and in Settings. The model is the same on every version: the Snug circle is the boundary, and everything to its left is the hidden section.

### macOS 27 (Golden Gate) and later

1. Grant Accessibility access when asked. macOS 27 draws the menu bar as a single surface, and Accessibility is the only way for Snug to see which icons are in it
2. Hold **Cmd** and drag a menu bar icon to the left of the Snug circle to hide it — this works whether Snug is open or closed
3. Click the circle to open Snug (hidden icons return) or close it (they disappear again)
4. When closed, the filled circle shows how many icons are hidden
5. Right-click the circle to see hidden apps and open their menus, or to reach Preferences
6. To keep an icon visible, open Snug, Cmd-drag the icon to the right of the circle, and close Snug again

Things to know on macOS 27:

- Hiding is per app. An app with several icons hides and shows them together, and the right-click menu lists one row per app
- An app that launches while Snug is closed starts hidden. Open Snug and drag it right of the circle to keep it visible
- While Snug is closed, clicking the clock does not open Notification Center. This is a limitation of the macOS 27 mechanism
- If you show Focus in the menu bar, macOS hides it while Snug is closed and brings it back just after Snug opens, which shifts any icons to its left. Hold **Cmd** and drag Focus to the far left of your menu bar icons so nothing moves
- Snug must run from your Applications folder. Elsewhere, macOS hides Snug's own circle along with everything else

### macOS 26 and earlier

1. Hold **Cmd** and drag menu bar icons to the left of the open circle separator
2. Click the Snug icon to toggle — the circle splits open or closes shut
3. When closed, the filled circle shows the count of hidden items
4. Right-click the icon to see a list of hidden items and access preferences

## License

[MIT](LICENSE)

Copyright (c) 2025-2026 Studio Knowhere Ltd
