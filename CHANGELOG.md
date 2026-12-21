# Changelog

## 1.3 — first public release

- A signed, notarized download. Drag `tuckie.app` from the DMG to Applications and you're done.
- An app icon.
- **Check for Updates…** in the right-click menu. It asks GitHub once, when you click it, and never in the background.
- The bundle identifier is now `com.jaimeortega.tuckie`. If you ran an earlier build from source, turn **Launch at Login** on again, and set `autoHideDelay` again if you'd changed it.

## 1.2 — 2026-10-14

- Fixes the leak on macOS 26. Each time the pointer crossed to another device with Universal Control, AppKit leaked a screen-wide layer tree from the separator, about 0.9 MB per crossing, and none of it showed in RSS. tuckie now releases those trees itself. See [docs/memory.md](docs/memory.md).
- Starts tucked as soon as the menu bar has placed both items, not after a fixed delay that could lose the race on a slow login.
- Compares item order by distance from the menu bar's right edge, so two displays no longer confuse it.

## 1.1 — 2026-08-24

- `kill -USR1 $(pgrep -x tuckie)` toggles, for scripts and hotkey tools.
- Orders the screen-wide separator window out while tucked. This didn't stop the leak; 1.2 does.

## 1.0 — 2026-08-17

- One dot in the menu bar. Click to open the pocket, click again or wait 30 seconds to tuck it away.
