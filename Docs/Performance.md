# Measuring NexusBar

Run `./Scripts/benchmark.sh` in the project folder. Keep the Mac awake, close the dashboard and leave the status item untouched. The script builds the optimized executable, uses a temporary directory and starts with factory settings. It waits five seconds before measuring about 45 seconds of awake time. Runs shorter than 44 seconds fail the script's duration check.

## Reference measurement

| Scenario | Elapsed | App CPU | Child CPU | Peak app RSS |
| --- | ---: | ---: | ---: | ---: |
| Headless release, Mac provider only | 45.08 s | 0.045% | 0.000% | 22.69 MiB |

This Apple Silicon run included native counters, SQLite history, rules and menu-label formatting. It collected 16 local samples including warmup. It excluded WindowServer, the status button, visible charts and connected integrations. The numbers describe a single headless run. Do not use them as a budget for an interactive dashboard. The under-1% idle CPU goal still needs validation with the full desktop and connected sources.

CPU is the change in user and system CPU time from getrusage divided by elapsed uptime, as a percentage of one logical core. Child CPU counts terminated child processes. RSS is the process high-water mark including startup. The **Top CPU** list uses per-process Mach ticks converted to nanoseconds with the host timebase.

## Repeat with your own setup

1. Start the installed app with your usual settings and allow a few polling intervals for baselines.
2. In Activity Monitor, sample NexusBar for at least five minutes with the panel closed. Note CPU, memory, energy impact and any SSH or kubectl processes.
3. Repeat with the dashboard open, first on MacBook and then on Network. Treat those as separate workloads.
4. Compare the same workloads with battery saver enabled. If reporting a regression, include the build, panel state and polling intervals. Omit hostnames, account details and raw telemetry.

Use `./Scripts/benchmark.sh --collector-benchmark` to measure the model and collectors without AppKit. Run `./Scripts/test.sh` for the CPU timebase regression check, synthetic provider fixtures and database tests.
