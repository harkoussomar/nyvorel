# Nyvorel memory audit

The shell was the largest Nyvorel component measured on the physical session.
Before changes, Quickshell used **426 MiB PSS / 386 MiB private** in the first
sample; the compositor was **118 MiB PSS**, and the Nyvorel Operations monitor
was **4 MiB PSS**. Together those processes accounted for about **3.5%** of the
15,568 MiB installed usable RAM. EasyEffects was another 132 MiB PSS and PipeWire,
PipeWire Pulse, and WirePlumber together used about 46 MiB PSS. Those are separate
processes. SDDM's service cgroup was about 182 MiB; protected process mappings
prevented a PSS comparison for that service.

PSS divides shared mapped pages among the processes using them. The shell's
roughly 670 MiB RSS included shared libraries and fonts; its service cgroup also
charged filesystem cache and graphics buffers. GPU driver counters can include
shared buffers or overlap kernel accounting, so they are not added to process
PSS. At the time of sampling, the machine had about 8.2 GiB available, no swap
in use, and zero reported memory-pressure averages. See the [Linux kernel
memory accounting documentation](https://docs.kernel.org/filesystems/proc.html).

## Controlled comparison

Same machine and Quickshell binary, isolated 1920 × 1080 Wayland output, software
renderer, a synthetic 2560 × 1440 wallpaper, and a synthetic clipboard containing
1,000 records. Measurements are medians of three samples per state in the same
benchmark sequence. The allocator column uses the tested service environment
with four jemalloc arenas and shorter page decay.

| Quickshell PSS, MiB | Before | Code changes | Code + allocator |
| --- | ---: | ---: | ---: |
| Cold idle | 351 | 322 | 260 |
| Launcher open | 359 | 331 | 245 |
| Clipboard open | 402 | 367 | 295 |
| Control Center open | 382 | 361 | 286 |
| Settled after closing panels | 362 | 334 | 289 |

The benchmark measures the shell process, not its helpers or GPU driver memory.
It did not measure first-open latency, and the software renderer means its
absolute values should not be substituted for measurements on the live desktop.
The final fuzzy cache and queue bounds were verified separately, so no extra
savings are attributed to them in the table.

## Changes kept

- Load clipboard history only in clipboard mode or for an explicit paste
  action. Index it only when a fuzzy query needs it. Leaving clipboard mode
  releases the in-memory list and index; the database and result count are
  unchanged. Refresh notifications from the clipboard watcher continue to work.
- Use plain search result records rather than allocating a native QML object
  for every match. Bound the fuzzy match caches and release drained queue entries.
- Stop preloading a separate, unused wallpaper directory scan at startup.
  Keep wallpaper apply IPC available and the switcher's existing gallery.
- Reduce jemalloc retention for the Quickshell service. The setting is local to
  that service and is ignored by builds without jemalloc. See the [jemalloc
  decay and arena options](https://jemalloc.net/jemalloc.3.html).

Unloading the full search UI and more bar panels lowered some startup samples
but raised proportional memory substantially after opening Control Center, so
those changes were dropped. Clipboard, wallpaper caches, applications, Hyprland,
and other services were left intact.

Both launcher layouts passed the 1,000-entry clipboard test, including a fuzzy
query, releasing clipboard data on close, and reopening. The main shell service
was updated on the live session; it loaded successfully. PSS was 418 MiB
before that service restart, 287 MiB shortly after it, and 267 MiB in a later
settled sample. The live comparison includes the effect of restarting a
long-running process; the controlled runs above better isolate the savings
attributable to the changes.
