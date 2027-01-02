# ztop

A Linux terminal system monitor written in Zinc. It reads Linux procfs and sysfs
counters, uses `statvfs` for filesystem capacity, and draws with ncurses.

Build from the repository root with the Zinc compiler and the ncurses development
library installed:

```sh
bin/zinc build --offline examples/ztop
examples/ztop/build/ztop
```

The full dashboard requires at least 112 columns and 38 rows. Smaller terminals
use a compact layout. A rotating Zinc logo appears when there is room.

Controls:

- `q` quits, Space pauses or resumes sampling, and `+` / `-` change the interval.
- `/` filters process names. Enter an empty filter to clear it.
- `m`, `c`, `p`, `a`, `u`, and `h` sort by memory, CPU, PID, name, user, or thread count. `r` reverses the sort. Arrow keys select a process,
  and Enter opens its details.
- `t` and `k` ask for confirmation before sending TERM or KILL to the selected
  process. These actions require Linux pidfd support and permission to signal
  the target. The confirmation checks the process identity.
- `n` cycles network interfaces, `g` toggles the process tree, `v` cycles color themes, and `?` opens help.
- Mouse clicks select processes and sorting headers. The wheel moves selection,
  and double-click opens details when the terminal supports mouse input. Click
  or drag the process scrollbar to move through the filtered list.

CPU percentages for individual processes are relative to one logical CPU.
The CPU and per-interface network graphs retain up to 240 samples. The network graph shows download
above upload using per-interface rates. Network totals are interface counters
since boot or interface reset. Filesystem usage uses space available to an
unprivileged user. Disk I/O rates appear for mounts backed by a device reported
in `/proc/diskstats`.

CPU, GPU, battery and temperature details depend on the counters exposed by the
hardware and kernel. GPU utilization and memory figures are omitted when they
are unavailable. Process commands and usernames may be unavailable because of
permissions or processes exiting while they are sampled.
