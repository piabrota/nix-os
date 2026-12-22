# The metrics file, schema version 1

`piabrota metrics-collect` (`scala/metrics/Collect.scala`) writes one file for each host,
`/run/metrics-web/<name>.json`, every 10 seconds, and never a half file: it writes a temp file in the same folder and renames it. The page reads it at
`/data/<name>.json`. The file stays under 8 KB.

The workstation file contains aggregate metrics and OS version. Only the VPS files include
process and unit names, deployed inventory, and public site data.

A reader must ignore keys it does not know and survive keys that are missing. A new key that old
readers can ignore does not change `v`. A change of meaning, or a key that must go, makes `v` 2.

```json
{
  "v": 1,
  "host": "piabrota2",
  "label": "piabrota2 (KVM 4)",
  "ts": 1793925130,
  "interval": 10,
  "uptime_s": 175741,
  "vcpus": 4,
  "load": [0.61, 0.27, 0.10],
  "cpu": { "total_pct": 1.2, "cores": [1.8, 0.4, 1.1, 1.5] },
  "mem": { "total": 16770539520, "used": 2028146688, "available": 14742392832,
           "swap_total": 8384933888, "swap_used": 3432448 },
  "disk": { "root_total": 211280117760, "root_used": 46531555328 },
  "mem_detail": { "buffers": 192512000, "cached": 1600000000, "shmem": 9306112, "dirty": 2640000 },
  "tasks": { "threads": 412, "running": 2, "blocked": 0, "forks_per_s": 3.1, "ctxt_per_s": 2140 },
  "fds_open": 2816,
  "net": { "rx_bps": 48200, "tx_bps": 131000, "rx_total": 91000000000, "tx_total": 240000000000 },
  "sockets": { "tcp": 58, "tcp_tw": 21, "udp": 6 },
  "disk_io": { "read_bps": 4096, "write_bps": 286720, "read_total": 19000000000, "write_total": 42000000000 },
  "pressure": { "cpu": { "some": 1.2, "full": 0 }, "memory": { "some": 0, "full": 0 },
                "io": { "some": 0.4, "full": 0.3 } },
  "procs_total": 127,
  "services_running": 58,
  "inventory": { "agents": 9, "apps": 0, "mcp": 2, "packages": 161, "plugins": 20, "rigs": 4,
                 "sites": 7, "timers": 14, "skills": 60, "skills_bundled": 44 },
  "system": { "nixos": "26.05.20261101.02c087f", "generation": 184 },
  "domains": { "ts": 1793925100, "up": 2, "total": 3, "views": 32, "visitors": 6,
               "list": [ { "name": "metrics.piabrota.art", "code": 200, "up": true, "views": 23, "visitors": 4 },
                         { "name": "hermes.piabrota.art", "code": 401, "up": true, "views": 9, "visitors": 2 },
                         { "name": "lofi.piabrota.art", "code": 0, "up": false, "views": 0, "visitors": 0 } ] },
  "repo": { "name": "piabrota/nix-os", "commits": 230, "ts": 1793924800 },
  "top_mem": [ { "pid": 826708, "name": "hermes", "user": "hermes", "rss": 431386624, "cpu_pct": 0.3 } ],
  "top_cpu": [ { "pid": 826708, "name": "hermes", "user": "hermes", "rss": 431386624, "cpu_pct": 0.3 } ],
  "units": [ { "unit": "hermes-agent.service", "mem": 432435200, "max": 8589934592, "peak": 448835584 } ]
}
```

| Key | Meaning |
|---|---|
| `v` | Schema version, 1. |
| `host` | The name the file is for: `piabrota`, `piabrota2` or `piabrota3`. |
| `label` | What the page calls the host. |
| `ts` | Unix seconds when the run started. The page marks the host offline when this is more than 30 s old. |
| `interval` | Seconds between runs, as set by `piabrota.metrics.collector.interval`. |
| `uptime_s` | Seconds since boot (`/proc/uptime`). |
| `vcpus` | Number of `cpuN` lines in `/proc/stat`. |
| `load` | 1, 5 and 15 minute load average. |
| `cpu.total_pct` | Busy share of all vCPUs together, 0 to 100, between this run and the last. Busy is everything but idle and iowait. |
| `cpu_temp_c` | CPU package temperature in degrees Celsius, when a workstation sensor is available. |
| `gpu.usage_pct`, `gpu.temp_c` | First NVIDIA GPU's utilization and temperature in degrees Celsius, when available. |
| `gpu.vram_used_bytes`, `gpu.vram_total_bytes` | Used and total memory of the first NVIDIA GPU, in bytes. |
| `gpu.memory_activity_pct` | Percent of the driver sample spent reading or writing GPU memory. |
| `gpu.graphics_clock_mhz`, `gpu.memory_clock_mhz` | Current graphics and memory clocks in MHz. |
| `gpu.power_w`, `gpu.power_limit_w`, `gpu.pstate` | GPU power draw and limit in watts, and the NVIDIA performance state. |
| `gpu.encoder_pct`, `gpu.decoder_pct` | Video engine activity in percent. |
| `gpu.pcie_rx_mb_per_s`, `gpu.pcie_tx_mb_per_s` | GPU PCIe receive and transmit rates in MB/s as reported by NVIDIA. |
| `system.os` | Ubuntu version of the workstation. |
| `cpu.cores` | The same for each vCPU, in order. |
| `cpu.warming` | `true` only on the first run after a boot or a lost state: the CPU numbers are 0 then. Absent otherwise. |
| `mem.total`, `mem.available` | `MemTotal` and `MemAvailable`, in bytes. |
| `mem.used` | `MemTotal` minus `MemAvailable`, in bytes. |
| `mem.swap_total`, `mem.swap_used` | Swap, in bytes. |
| `disk.root_total`, `disk.root_used` | The filesystem of `/`, in bytes (`df`). |
| `mem_detail.buffers`, `.cached`, `.shmem`, `.dirty` | `Buffers`, `Cached`, `Shmem` and `Dirty` of `/proc/meminfo`, in bytes (0 when absent). |
| `tasks.threads` | Threads and processes the kernel schedules (the total of field 4 of `/proc/loadavg`). |
| `tasks.running`, `tasks.blocked` | `procs_running` and `procs_blocked` of `/proc/stat`. |
| `tasks.forks_per_s`, `tasks.ctxt_per_s` | New processes and context switches per second since the last run (`processes`, `ctxt` of `/proc/stat`). 0 on a first run. |
| `fds_open` | Open file handles of the system (first field of `/proc/sys/fs/file-nr`). Absent when it cannot be read. |
| `net.rx_bps`, `net.tx_bps` | Bytes per second received and sent since the last run, summed over every interface but `lo`, from `/proc/1/net/dev` (PID 1's namespace: the collector has `PrivateNetwork`). 0 on a first run or after a counter went back. |
| `net.rx_total`, `net.tx_total` | The same counters since boot, in bytes. `net` is absent when the file cannot be read. |
| `sockets.tcp`, `sockets.tcp_tw`, `sockets.udp` | TCP sockets in use and in TIME-WAIT, UDP sockets in use (`/proc/1/net/sockstat`). Absent when it cannot be read. |
| `disk_io.read_bps`, `disk_io.write_bps` | Bytes per second read and written since the last run, summed over whole disks (`sd*`, `vd*`, `xvd*`, `nvme*n*`; partitions and loops do not count), from `/proc/diskstats` sectors of 512 bytes. |
| `disk_io.read_total`, `disk_io.write_total` | The same since boot. `disk_io` is absent when no whole disk is listed. |
| `pressure.cpu`, `.memory`, `.io` | Pressure stall information: `some` (and `full`) is the `avg10` of `/proc/pressure/<name>`, the percent of the last 10 s that some (all) tasks waited for it. Absent when the kernel has no PSI. |
| `procs_total` | Processes read this run. It counts kernel threads. |
| `services_running` | Services that have a cgroup under `system.slice`, that is, that run now. |
| `inventory` | What the deployed configuration declares, counted by Nix at build time (docs/METRICS.md, "The inventory"): an object of whole numbers, at most 24 keys. Absent when `METRICS_INVENTORY` is not set; `{}` when its file is empty or missing. The collector keeps a line only when its key is lowercase letters and `_` (24 characters at most) and its count is a whole number of 9 digits at most. |
| `system` | Always an object; each key is absent when it cannot be read. |
| `system.nixos` | The first line of `/run/current-system/nixos-version` (`NIXOS_VERSION_FILE`), 64 characters at most of letters, digits and `._+-`. |
| `system.generation` | The number in `system-<n>-link`, the target of `/nix/var/nix/profiles/system` (`SYSTEM_PROFILE`): one for each deploy that changed the system. |
| `domains` | What `piabrota metrics-probe` (`scala/metrics/Probe.scala`) found, from `METRICS_PROBE`. Absent without a probe file, or when it has no `ts` line. |
| `domains.ts` | Unix seconds when the probe ran. The page greys the sites when it is more than 300 s older than `ts`. |
| `domains.list` | The sites of the host in the order Nix wrote them, at most 24: `name` (lowercase letters, digits, `.` and `-`, 64 characters at most), `code` (the HTTP code, 0 when nothing answered) and `up` (a code from 100 to 499). |
| `domains.up`, `domains.total` | How many of `list` are up, and how many there are. |
| `domains.list[].views`, `domains.list[].visitors` | The site's visits of the last 24 hours, from the probe file's `visits` lines (`piabrota.metrics.visits`; docs/METRICS.md, "Visits"): the pages a browser got, and the distinct addresses that got them. Counted by the hour, so the oldest hour leaves whole: the window is 24 to 25 hours. Absent when the host does not count visits. |
| `domains.views`, `domains.visitors` | The sums over `list`. An address that visited two sites counts twice. Absent when no site has visits. |
| `repo` | The commits of the repository, from the probe file. Absent until GitHub has answered once. |
| `repo.name` | `METRICS_REPO`, absent when it is not set. |
| `repo.commits`, `repo.ts` | The commit count of the branch, and Unix seconds when GitHub gave it. |
| `top_mem` | The 10 processes with the largest resident memory, biggest first; a tie goes to the lower pid. |
| `top_cpu` | The 10 processes with the largest `cpu_pct`, same order rule. |
| `top_*[].pid` | Process id. |
| `top_*[].name` | `comm` only, at most 15 characters. Printable ASCII: any other byte is `?`. Never a command line. |
| `top_*[].user` | The user name from `/etc/passwd`, else the uid as text, else `?`. |
| `top_*[].rss` | Resident memory in bytes (`statm`, pages times page size). |
| `top_*[].cpu_pct` | CPU time (user and system) used since the last run, as a percent of **one** vCPU: it can pass 100 on a busy multi-core process. An average over the interval, not an instant value. A process that began inside the interval counts all its time; the first run shows 0. |
| `units` | Services of `system.slice` that have a numeric `MemoryMax`, at most 12, the largest `mem/max` first. `[]` when the cgroup tree cannot be read. |
| `units[].unit` | The unit name. |
| `units[].mem`, `units[].max` | `memory.current` and `memory.max`, in bytes. |
| `units[].peak` | `memory.peak` in bytes. Absent when the kernel has no such file. |

## How the collector computes the numbers

- Rates (forks, context switches, network, disk IO): the counters of the last run are kept in the same
  state file (lines `K`, `N`, `D`), divided by the seconds between the runs.
- CPU: two samples of `/proc/stat`. The first is kept in `/run/metrics-state/<name>.state`, so a run
  never sleeps.
- Per process: the difference of `utime + stime` (fields 14 and 15 of `/proc/<pid>/stat`) divided by
  the clock ticks (`sysconf(_SC_CLK_TCK)`, what `getconf CLK_TCK` gives) and by the seconds between the runs (from `/proc/uptime`). The
  key is the pid and the start time (field 22), so a reused pid starts at 0. The line is parsed after
  its LAST `)`, because a name can hold spaces and parentheses.
- A process that ends while it is read has an empty file: it is skipped, with no error.
- Every string goes through `Awk.esc` (`scala/metrics/Awk.scala`): a backslash or a quote gets a
  backslash, and any byte outside printable ASCII becomes `?`. `Collect.test.scala` checks that a
  hostile name stays valid JSON.
