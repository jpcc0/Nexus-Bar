# Reading the numbers

A dash means missing, unsupported, inaccessible or waiting for a baseline. All rates require two usable snapshots. The app does not backfill downtime. Hover points in Charts for the value and timestamp. The small sparklines scale independently and show the last 60 samples. Use the comparison chart for shared axes.

## Mac

- Mach scheduler ticks provide per-logical-core use. Overall CPU is the mean of available logical cores. Apple Silicon E and P groups depend on explicit logical CPU IDs and cluster type from the I/O device tree. No assumed ordering.
- The memory estimate counts internal, wired and compressed physical pages less purgeable pages. Physical RAM is the denominator. Pressure and swap depend on kernel sysctl access. System thermal state uses ProcessInfo.
- Battery charge, cycles, estimated time on battery and raw maximum versus design capacity come from AppleSmartBattery. Health is an estimate and can differ from System Settings. Missing charge-time estimates while plugged in are normal. GPU device utilization depends on the accelerator's optional driver statistics. These registry properties are best effort and can vary with OS and hardware.
- Disk capacity covers the home filesystem. APFS free space differs from Finder's estimate with purgeable data. Read and write rates sum the available IOBlockStorageDriver counters across disks.
- Interface details use getifaddrs. Totals cover active en interfaces to reduce double counting through virtual adapters. Counter reset or wrap skips that interval. Transferred bytes sum sampled download and upload deltas. Interruptions, sleep and unsupported interfaces reduce coverage. DNS includes resolver caches. A failed ICMP test cannot distinguish a firewall from a down host.
- Accessible processes are ranked every ten seconds by CPU delta and resident memory. CPU is in units of one busy core. The first CPU ranking needs two scans. RSS can include shared pages. The app stores no process lists in SQLite.

## Linux and network

Linux CPU uses /proc/stat with idle and iowait excluded from busy ticks. Memory uses MemAvailable. Disk capacity comes from df on the configured path. Disk I/O sums whole sd, vd, NVMe and MMC devices. Traffic uses conventional en, eth, wl and bond interface names. Bridges, bonds and shared mounts can distort totals. Pick one non-overlapping storage path per host. CPU throttling uses the current vcgencmd throttled bit when readable. Container counts require preexisting noninteractive access to a supported runtime.

Cluster CPU is core weighted. Totals require the counter on every reachable Pi. Temperature summaries use available sensors. Availability is successful SSH probes over configured Pi count. Unreachable can mean authentication, host trust, a timeout or network failure. SSH duration includes multiplexing or connection setup, remote commands and transport. Separate ICMP mean round trips and packet loss use three pings. The comparison chart's historical availability is a fraction of observed probes. Retry backoff means it is not time-weighted uptime.

Topology shows configured monitoring paths and scheduled pod groups where a Kubernetes node name matches a configured host. API endpoints connect to the Mac as their observer. Pulses indicate a successful sample. Lines do not claim physical routing. The Tailscale CLI supplies active peer route information when available.

## Kubernetes and inference

Namespace CPU and memory sum reported regular container metrics and requests. They can be partial when metrics-server omits containers. Pending containers can have requests without measured usage. Health uses node readiness, pending or failed pods, CrashLoopBackOff and ready replica counts. PVC used bytes require mounted volume data in authorized kubelet summaries. Restart alerts compare pod UID counters across successive successful polls. A newly seen UID establishes its baseline. The app cannot determine whether a restart was planned.

Ollama reads /api/tags and optionally /api/ps. OpenAI-compatible bases append /models and llama.cpp appends /v1/models. Nexus reads /api/status and averages the supplied recent inference records. Models listed by an API can be available without being loaded. The app never runs an inference to estimate speed.

The [example response](../Examples/custom-status.json) is synthetic. Custom services may return these exact numeric fields or use comma-separated mappings such as `tokens=metrics.speed,queue=waiting`. Use milliseconds for ttft and response, tokens per second for tokens, bytes for modelMemory, percent for worker and cumulative counts for requests and failed. The app derives rpm from successive request counters if missing. Optional metrics endpoints parse recognized unlabelled Prometheus samples. Unknown series and labels are ignored. A successful HTTP health probe measures endpoint reachability only.

## History and incidents

The SQLite WAL database lives in `~/Library/Application Support/NexusBar`. Samples contain numeric measurements and source identifiers, including workload names. Configuration and exports are local plaintext files. The database does not contain API tokens or log bodies. Export rows use Unix seconds, a source ID, metric key, average, minimum, maximum, count and mode. Configured IDs survive display name changes. Telemetry may reveal private infrastructure names.

Ordinary samples retain full resolution for an hour, then minute buckets through the first day and 15-minute buckets thereafter. Weighted means and extrema survive downsampling. In a chart, a peak timestamp identifies the containing bucket. Retention defaults to 30 days. Expired space is reusable by SQLite. Active and overlapping incident windows are protected from deletion, with raw incident samples kept up to 24 hours before aggregation. A long outage can extend retention. Closing or disabling a source marks an open incident stopped when settings are reconciled.

The default rule requires two consecutive samples. Restart deltas trigger immediately. An unknown reading interrupts a pending threshold and cannot clear an open one. Critical severity covers temperature, disconnection, failed workloads and inference outages. Other rules produce warnings. Cooldown suppresses repeated notifications while preserving incident records. Replay spans five minutes before detection through five minutes after observed recovery, subject to actual sample coverage. Reopen the replay to include new samples from an ongoing incident. The track cursor uses the most recent nearby reading, with gaps for stale points. The evidence list reports local peaks exceeding the prior mean by over 30% and a minimum absolute change within 90 seconds of detection. Treat those as investigation leads. Workload tracks include up to six currently observed pods.

Capacity estimates use a positive least-squares trend for disk or memory utilization with at least eight points over one hour and R² above 0.5. They are omitted for weak trends or projections beyond ten years. Memory, in particular, can be reclaimed.
