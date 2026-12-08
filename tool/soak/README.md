# Soak: what builds up over a long session

A separate, hidden Chudder is driven for hours from the inside, and after each
round everything it holds is counted, to find what grows - memory, GPU memory,
handles, widgets, Dart objects - and what makes resizing slower the longer the
app runs.

## Run

```
flutter build windows --profile            # the VM service is needed: profile, not release
python tool/soak/soak.py --rounds 30       # ~1-2 min a round
python tool/soak/analyze.py build/soak/runs/<time> [--paths]
```

`tool/soak/local.json` (gitignored) holds the account the soak signs in with:
`{"server": "https://...", "username": "...", "password": "..."}`. Use a test
server and account nobody watches on: the soak plays films on it (playback
reports go to `/System/Ping`, so resume points stay put). Each run makes a
scratch profile of its own under `--data` (default `build/soak`) with settings
sync and shared memories off, sound at 0.

Not while someone games on the PC: the soak's GPU load costs them frames, and
theirs makes the soak's timings worthless.

The window sits beyond the right edge of the desktop and is never activated;
no input goes into Windows. Steps run through the app's benchmark mode
(`lib/perf_bench`, `--perf-bench`): the driver sends them over the VM service
(`ext.chudder.soak.run`) and reads `ext.chudder.soak.census`.

## A round

Every Home tab; search (suggestions, results, a result opened); a deep stack
of details pages (films, a person, a show, a season, an episode) with the
item menu; a library grid scrolled, a filter popover, a film opened from it,
tabs switched with their stacks kept, then backed out; a film played, sought,
every subtitle and audio track picked, the floating player, back to full,
stopped; an episode and the next one; the settings pages. Then two resize
sweeps of the app's own window through the 960 and 600 breakpoints: one
timed, one counting widget builds and layouts (`debugProfileBuildsEnabled`,
which slows it down, so its times are not used).

## What is recorded (run folder)

| file | what |
| --- | --- |
| `rounds.csv` | per round: private bytes, working set, GPU Total Committed, handles, GDI/USER objects, threads, Dart heap, elements, render objects, layers, focus nodes, running animations, image cache, crash log entries, resize first-frame / build / raster p50 and p95, builds and layouts per counted sweep |
| `classes.csv` | per round: instances and bytes of every Dart class with >= 20 instances or >= 64 KB, and of a watch list (players, connections, timers, animations) at any count - after a GC |
| `census-NNN.json` | elements, render objects and layers by type |
| `sweep-NNN.json` | every resize step |
| `heap-NNN.data` | full heap snapshots (first, middle, last round): length-prefixed chunks as the VM sends them, for `HeapSnapshotGraph.fromChunks` |
| `growth.csv`, `paths.txt` | from `analyze.py`: growth per class, and retaining paths of the top growers (`--paths` needs the app still up: `soak.py` runs it before it stops the app; with `--keep` run it yourself) |

GPU memory is the `GPU Process Memory\Total Committed` counter; per-process
`Dedicated Usage` is wrong on the D3D11 renderer.
