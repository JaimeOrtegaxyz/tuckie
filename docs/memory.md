# Memory: the separator leak

## What leaks

Collapsing works by stretching the separator status item to screen width (2576 pt here). On macOS 26 that window can end up drawn at full width, which costs one full-width surface: 5152 × 44 px BGRA, 896 KB, on the 4.5K iMac, and 224 KB on a 1x display. Once it has been drawn, the window server orphans a copy of that surface every time the window hops between displays (focus moving between monitors, Universal Control). The copies are charged to tuckie as **Owned physical footprint (unmapped)**. They get swapped out, so RSS never sees them.

Measured on Jaime's iMac (iMac 4.5K + HP E243, macOS 26.5.2):

| build | span | footprint |
|---|---|---|
| v1.0 | 3.3 days | 14 → 289 MB |
| v1.1 (orders the wide window out while tucked) | 7.4 days | 34 → 645 MB |
| v1.1, installed copy, up since login | 7.4 days | 808 MB, ~900 orphaned 896 KB regions |

Growth is flat overnight and steps up during the day, about 100 MB per active day.

What was ruled out, by driving a separate test copy (bundle `com.tuckie.test`):

- 20 open/tuck cycles: 0 orphans.
- 20 forced same-screen relayouts: 0 orphans.
- Appearance flips: 0 orphans.
- A copy that never ordered the window out leaked in lockstep with the live app, at the same timestamps. A copy that ordered it out during `collapse()` stayed clean over the same 20 minutes of real use.
- Forcing the wide window on screen, then ordering it out later, did **not** stop the orphans. So "ordered out" isn't enough once the full-width surface exists.

## The fix (1.2)

1. Hide the separator button before stretching it, so nothing screen-wide is ever drawn.
2. Order the window out again whenever it moves or changes visibility while tucked, because macOS can bring it back.

## Soak-testing

The leak needs real desktop use on a multi-display setup. Synthetic triggers didn't reproduce it, including moving the window to the other display by hand. So soak over at least one normal working day and compare against a known-leaky build if one is running.

Sampler, one line every 10 minutes:

```zsh
#!/bin/zsh
# tuckie soak sampler. Stop with: pkill -f tuckie-soak
out=~/tuckie-soak.csv
[ -f $out ] || echo "time,footprint,owned_unmapped,surfaces" > $out
while true; do
  p=$(pgrep -x tuckie | head -1)
  if [ -n "$p" ]; then
    f=$(footprint -p $p 2>/dev/null)
    fp=$(echo "$f" | grep -oE 'Footprint: [0-9.]+ [KMG]B' | head -1 | cut -d' ' -f2-)
    ou=$(echo "$f" | grep -E 'Owned physical footprint \(unmapped\)$' | awk '{print $1$2}')
    n=$(vmmap $p 2>/dev/null | grep -E '^owned unmapped ' | grep -cE '\[ *(2[0-9][0-9]|[3-9][0-9][0-9])K +[0-9.]+K +[0-9.]+K +(2[0-9][0-9]|[3-9][0-9][0-9])K\]')
    echo "$(date '+%m-%d %H:%M'),$fp,${ou:-0},$n" >> $out
  fi
  /bin/sleep 600
done
```

`surfaces` counts orphaned owned regions of 200–999 KB, i.e. full-width separator copies. It's the clearest signal. A healthy build keeps `owned_unmapped` near zero, holds `surfaces` at a handful at most, and stays flat across a working day. A leaking build adds dozens of surfaces a day.
