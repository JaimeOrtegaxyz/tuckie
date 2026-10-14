# Memory: the replicant leak

## What leaks

On macOS 26 a status item is scene-backed (`NSSceneStatusItem` over FrontBoardServices). When
the system needs a copy of the item for another menu bar — every Universal Control crossing to
another device, some Space transitions — it asks the app for a *replicant* scene. AppKit answers
in `-[NSSceneStatusItem _setupReplicantScene:]` by building a second `NSStatusBarWindow` of the
item's length, which gets its own `CAContext`: a layer tree hosted in the window server, backed
by a surface the size of the window. When the system tears the replicant down
(`_destroyReplicantScene:`), the window is freed but the context is not, and its surface stays
charged to the app as **Owned physical footprint (unmapped)**. The pages get swapped out, so
RSS never sees them.

tuckie has two items, so each crossing leaks two contexts: a few KB for the dot, and one
full-width surface for the separator (896 KB on the 4.5K iMac at 2x, 224 KB on a 1x display).

Measured on Jaime's iMac (iMac 4.5K + HP E243, macOS 26.5.2):

| build | span | footprint |
|---|---|---|
| v1.0 | 3.3 days | 14 → 289 MB |
| v1.1 (orders the wide window out while tucked) | 7.4 days | 34 → 645 MB |
| v1.1, installed copy, up since login | 8.5 days | 907 MB, **1081 `CAContext`, 1080 `CALayer`, 4 `NSStatusBarWindow`** in `heap` |

Growth is flat overnight and steps up during the day, about 100 MB per active day — in step with
Universal Control activations, not with display hops, toggles, relayouts or appearance changes.

What was ruled out, by driving test copies (bundles `com.tuckie.test`, `.test2`, `.test3`):

- 20 open/tuck cycles, 20 forced same-screen relayouts, appearance flips: nothing.
- Hundreds of window hops between displays (`NSWindowDidChangeScreenNotification`): nothing.
- Hiding the button before stretching, and ordering the window out: nothing. The separator's
  *replicant* window is 2576×30 and visible while the primary is ordered out; the surface is
  the replicant's.
- Four Universal Control round trips, on demand: +8 contexts in the test copy, +8 in the
  live app, +2 full-width surfaces per round trip.

Thaw (an Ice fork) reports the same owned-unmapped growth class on macOS 26 (#933, #1129), and
Hidden Bar #386 shows the same 800+ `CAContext` signature. Every stretched-separator app has it.

## The fix (1.2)

`Sources/ReplicantLeak.swift`. Swizzle `_setupReplicantScene:` to remember the one `CAContext`
it creates (diff of `+[CAContext allContexts]` across the call), keyed by the scene. Swizzle
`_destroyReplicantScene:` to, 0.5 s after the original, check that no window in `NSApp.windows`
still hosts that context (root layer's `context`), then `context.layer = nil` and
`[context invalidate]`. The 16-byte context object itself stays, the window-server surface goes.
All private API looked up by name; a no-op on systems without `NSSceneStatusItem`.

Proven on demand: four crossings, eight contexts created, eight invalidated, owned footprint 0
throughout, while the live v1.1 app gained 10 MB in the same minute. Items kept working.

Also: the separator length is only rewritten on screen changes when the value actually changed.
On 26 every status item write is a scene commit, and Thaw found those cost too.

## Checking it

```sh
footprint -p $(pgrep -x tuckie)            # Footprint, and the "Owned physical footprint (unmapped)" line
heap $(pgrep -x tuckie) | grep -E ' CAContext +ObjC'   # object count; grows by 2 per crossing either way
vmmap $(pgrep -x tuckie) | grep -cE '^owned unmapped .*\[ *[2-9][0-9][0-9]K '   # full-width surfaces: should stay ~0
```

A healthy build keeps owned-unmapped near zero and the surface count at 0–2 across a working
day of Universal Control use. The context *object* count still grows (it's the leaked 16-byte
shell), but each is empty.

Quick on-demand test: cross to another device with Universal Control and back a few times, then
run the `vmmap` line. The fast proof needs a second device; without one, soak over a working day
next to a known-leaky build and compare.

## Sampler

One line every 30 s, stops itself when the process it watches exits:

```zsh
#!/bin/zsh
# usage: sampler.zsh <process-name> >> log
n=$1
while p=$(pgrep -x $n | head -1); [ -n "$p" ]; do
  f=$(footprint -p $p 2>/dev/null)
  fp=$(echo "$f" | grep -oE 'Footprint: [0-9.]+ [KMG]B' | head -1 | cut -d' ' -f2-)
  ou=$(echo "$f" | grep -E 'Owned physical footprint \(unmapped\)$' | awk '{print $1$2}')
  s=$(vmmap $p 2>/dev/null | grep -E '^owned unmapped ' | grep -cE '\[ *[2-9][0-9][0-9]K ')
  c=$(heap $p 2>/dev/null | grep -E ' CAContext +ObjC' | awk '{print $1}')
  echo "$(date '+%m-%d %H:%M:%S') $n fp=$fp owned=${ou:-0} surfaces=$s ctx=${c:-?}"
  /bin/sleep 30
done
```
