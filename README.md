<p align="center">
  <img src="tuckie-logo.svg" alt="tuckie" height="150">
</p>

<br>

tuckie hides the menu bar icons you don't need to see, behind one dot.

I had Hidden Bar up there for a while. Lovely little thing. Then one day Activity Monitor said it was using 2.3 GB on my 8 GB iMac, and there were already open issues about it. I could have forked it and tried the fixes. Instead I wondered how hard it could be to write the same small idea from scratch, without the leak.

Harder than it looked. Mine leaked too. The leak turned out to be in macOS 26 itself, and it hits any app that hides icons this way. It took two months and a lot of measuring to find it and work around it. The story is in [docs/memory.md](docs/memory.md).

## What it does

One dot in your menu bar. `●` means there's a pocket here. Click it and it opens: the dot goes hollow, `○`, and a thin bar `|` appears marking the fold. Everything to the left of the bar lives in the pocket. Click again, or wait 30 seconds, and it all tucks back in behind the dot.

That's the whole app. One quiet mark when closed, two when open.

**Download:** [latest release](https://github.com/JaimeOrtegaxyz/tuckie/releases/latest) · macOS 13+ · Apple Silicon only (not tested on Intel)

## Install

Download the `.dmg` from [Releases](https://github.com/JaimeOrtegaxyz/tuckie/releases/latest), drag `tuckie.app` into Applications and open it. Then right-click the dot and turn on **Launch at Login**.

## Use

- **Left-click the dot**: open or tuck. Clicking the bar tucks too.
- **Right-click** (or ctrl-click) the dot: the menu. Auto-hide on or off, launch at login, check for updates, quit.
- **⌘-drag** any menu bar icon to the left of the bar to put it in the pocket. Anything to the right of the bar stays put.
- New apps sometimes drop their icon on the wrong side. ⌘-drag it over. That's macOS, not tuckie.
- `kill -USR1 $(pgrep -x tuckie)` toggles too, for Raycast scripts and hotkey tools.

If you ⌘-drag the bar to the *right* of the dot, tuckie won't tuck and beeps at you instead, because tucking would push the dot itself off-screen with no way back. Drag the bar back.

## Tweak

```sh
defaults write com.jaimeortega.tuckie autoHideDelay -int 10   # seconds, default 30
```

Takes effect the next time it schedules a hide.

## How it stays small

macOS has no API for hiding another app's menu bar icon, so every app like this uses the same trick: when you collapse, the separator gets very wide and pushes everything to its left off the screen. tuckie keeps that width bounded to your screen. A huge fixed width makes the menu bar's layout engine struggle over time.

On macOS 26 that isn't enough. Each time your pointer crosses to another device with Universal Control, the system asks the app for a *replicant* of each menu bar item. AppKit builds a second window for it, with its own layer tree, and on the way back it frees the window but not the layer tree. For a screen-wide separator that's about 0.9 MB per crossing, and it sits in swap, where RSS can't see it. tuckie pairs each replicant with the layer tree made for it and releases that tree once the system is done with the replicant. It's a workaround for an AppKit bug, done through private API looked up by name. On macOS 13–15, where the bug doesn't exist, it does nothing.

The rest is just being careful:

- The three glyphs are drawn once and reused. No SF Symbols, no asset catalog.
- One timer for auto-hide, always invalidated before it's replaced, with tolerance so the system can coalesce it.
- One notification observer, registered once.
- No global mouse monitor. Auto-hide checks where the pointer is at the moment it fires.
- No background update checks. **Check for Updates…** asks GitHub when you click it, and that's the only time tuckie touches the network.
- While tucked there is no timer at all. The process sleeps until you click.

The goal is a footprint that settles around 13 MB at 0.0% CPU and stays there. If yours doesn't, that's a bug, and tuckie notices on its own: if its footprint ever crosses 100 MB it writes one line to the system log asking you to file an issue.

## Check it isn't leaking

```sh
footprint -p $(pgrep -x tuckie)
```

Run that today and again in three days. Same number, or [file an issue](https://github.com/JaimeOrtegaxyz/tuckie/issues/new?template=memory.yml).

Use `footprint`, not `ps` or RSS. v1.1 leaked 800 MB while its RSS read a spotless 7 MB, because the leak sat in swap. `footprint` reports what Activity Monitor's Memory column shows, wherever the pages live.

## Build from source

```sh
git clone https://github.com/JaimeOrtegaxyz/tuckie
cd tuckie
make install
```

That builds it, puts it in `/Applications` and opens it. Needs the Xcode Command Line Tools (`xcode-select --install`). No Xcode, no dependencies.

`make run` rebuilds and relaunches from the repo, for hacking on it. `make clean` tidies up.

## Thanks

To [Hidden Bar](https://github.com/dwarvesf/hidden), which kept my menu bar tidy before tuckie existed, and which is actively maintained again.

## License

MIT. See [LICENSE](LICENSE).
