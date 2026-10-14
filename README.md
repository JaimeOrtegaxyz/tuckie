<p align="center">
  <img src="tuckie-logo.svg" alt="tuckie" height="150">
</p>

<br>

Hidden Bar was quietly eating 2.3 GB of RAM on my 8 GB iMac. A menu bar app. Something whose entire job is to make a few icons go away was sitting on a third of the machine's memory and helping shove Chrome and Codex out of it. When I went looking, the leaks were known upstream and had been open for months.

That's a lot of failure for a very small idea, so I wrote the small idea myself.

tuckie puts one dot in your menu bar. `●` means there's a pocket here. Click it and it opens: the dot goes hollow, `○`, and a thin bar `|` appears marking the fold. Everything to the left of the bar is what lives in the pocket. Click again, or wait 30 seconds, and it all tucks back in behind the dot. That's it. That's the app.

No arrows, no `•••`, nothing borrowed from Hidden Bar or Bartender. One quiet mark when closed, two when open.

## How it works, and why it doesn't leak

Same trick every one of these apps uses, because macOS has no API for hiding another app's status item: when you collapse, the separator gets very wide and shoves everything left of it off the screen. Hidden Bar used a 10,000-point constant for that width and the menu bar layout engine choked on it over time. tuckie bounds it to your screen width.

That alone isn't enough on macOS 26. There, status items are scene-backed, and every time your pointer crosses to another device with Universal Control the system asks the app for a *replicant* of each item: AppKit builds a second window of the item's length, with its own window-server layer tree, and on the way back it frees the window but never the layer tree. For a screen-wide separator that's a ~0.9 MB surface charged to the app per crossing, invisible to RSS because it sits in swap. v1.0 collected 289 MB of those in three days; v1.1 ordered the wide window out while tucked, which did nothing, and reached 900 MB in a week.

So tuckie now pairs each replicant with the layer tree AppKit made for it and releases that tree itself once the system has torn the replicant down. It's a workaround for an AppKit bug, done through private API looked up by name, and a no-op on macOS 13–15 where the bug doesn't exist. The details and how to soak-test it are in [docs/memory.md](docs/memory.md).

The rest is just not being sloppy:

- The three glyphs are drawn once and reused. No SF Symbols, no asset catalog. Hidden Bar rebuilt its images on every click.
- One timer for auto-hide, always invalidated before it's replaced, with tolerance so the system can coalesce it.
- One notification observer, registered once.
- No global mouse monitor. Auto-hide checks where the pointer is at the moment it fires, not continuously.
- While tucked there is no timer at all. The process is asleep: zero idle wakeups until you click.

The goal is a footprint that settles around 13 MB, 0.0% CPU, 112 KB binary, and stays there. If yours doesn't, that's a bug — and tuckie notices on its own: if its footprint ever crosses 100 MB it writes one line to the system log telling you to file an issue.

## Install

```sh
git clone https://github.com/JaimeOrtegaxyz/tuckie
cd tuckie
make install
```

That builds it, drops it in `/Applications` and launches it. Then right-click the dot and turn on **Launch at Login**.

Needs Xcode Command Line Tools (`xcode-select --install`). No Xcode, no dependencies.

## Use

- **Left-click the dot**: open or tuck. Clicking the bar tucks too.
- **Right-click** (or ctrl-click) the dot: menu. Auto-hide on/off, launch at login, quit.
- `kill -USR1 $(pgrep -x tuckie)` toggles too, for Raycast scripts and hotkey tools.
- **⌘-drag** any menu bar icon to the left of the bar to put it in the pocket. Anything to the right of the bar stays put.
- New apps sometimes drop their icon on the wrong side. ⌘-drag it over. That's macOS, not tuckie.

If you ⌘-drag the bar to the *right* of the dot, tuckie refuses to tuck and beeps at you, because doing so would push the dot itself off-screen with no way back. Drag it back.

## Tweak

```sh
defaults write com.tuckie.app autoHideDelay -int 10   # seconds, default 30
```

Takes effect next time it schedules a hide.

## Check it isn't leaking

```sh
footprint -p $(pgrep -x tuckie)
```

Run that today, run it in three days. Same number, or file an issue.

Not `ps`, and not RSS. v1.1 leaked 800 MB while its RSS read a spotless 7 MB, because the leak sat in swap where RSS can't see it. `footprint` reports what Activity Monitor's Memory column shows, wherever the pages live.

## Iterate

```sh
make run     # rebuild + relaunch from the repo, for hacking on it
make clean
```
