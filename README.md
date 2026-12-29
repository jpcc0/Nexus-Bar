# NexusBar

**A native macOS menu bar monitor for your Mac and home lab.** Check CPU and memory at a glance, see which hosts are reachable, and open the dashboard to investigate a spike across machines, pods and inference services.

<p align="center">
  <img src="Docs/Tour.gif" width="420" alt="Animated demo of the NexusBar menu switching from Overview to Cluster, Network and AI, with changing readings and sparklines">
  <br>
  <sub>12-second tour · simulated data · <a href="Docs/Overview.png">Static overview</a></sub>
</p>

[Get started](#get-started) · [Configure a lab](#configure-a-lab) · [Screenshots](#screenshots) · [Troubleshooting](Docs/Troubleshooting.md)

## Get started

You need **macOS 13 or later**, Git and an Apple Swift toolchain with the macOS SDK. Use Xcode or the Command Line Tools. Run `xcode-select --install` if the tools are missing. NexusBar uses SwiftUI, AppKit, Swift Charts, IOKit and SQLite. There are no third-party runtime libraries.

1. Choose **Code → Download ZIP** and extract it, or clone this repository with GitHub Desktop.
2. Open Terminal in the project folder containing `Package.swift`.
3. Build and launch the disconnected demo.

~~~sh
./Scripts/build.sh release
open dist/NexusBar.app --args --demo --dashboard
~~~

The orange **DEMO · SIMULATED** label marks synthetic readings. Try **Alerts** and expand the recovered temperature incident. Drag the timeline through the spike to compare host CPU, network latency and the inference queue. Demo history stays in memory. Demo mode never contacts remote services or sends notifications.

Choose **Settings → Return to live monitoring** to use your Mac's counters. On a fresh install only the Mac is monitored. A dash means a reading is unavailable or still needs a second sample.

### Install for daily use

Quit the demo from the menu bar, then run the installer from the same folder.

~~~sh
./Scripts/install.sh
~~~

The installer builds the app, backs up any existing copy in `~/Applications`, installs NexusBar there and launches it. Builds are locally signed by default. This repository does not distribute a notarized binary.

| Action | Where to find it |
| --- | --- |
| Open the compact panel | Click the waveform or its metrics in the menu bar. |
| Open the dashboard | Click the diagonal arrows or **Dashboard**. |
| Change menu metrics, order and refresh | **Settings → General**. Use the arrows to reorder and **Apply changes** to save. |
| Launch at login or reduce polling | **Settings → General**. Battery saver doubles polling intervals and pauses topology motion. |
| Refresh, open Settings or quit | Right-click the menu bar item. |

## Configure a lab

Every integration is optional. Add one host first, confirm its readings, then expand the setup. **Apply changes** saves the draft and restarts polling.

### Linux, Raspberry Pi and Proxmox

NexusBar uses the system OpenSSH client. It collects Linux counters through read-only commands without installing an agent. Configure an existing noninteractive SSH key and verify the host key through a trusted channel first. A password prompt cannot be answered by a background poll.

For example, replace the placeholders below with your own host and account in `~/.ssh/config`. The example hostname is deliberately non-routable.

~~~sshconfig
Host lab-atlas
    HostName atlas.example.invalid
    User monitor
    IdentityFile ~/.ssh/id_ed25519_lab
    IdentitiesOnly yes
    StrictHostKeyChecking yes
~~~

Check access from Terminal before adding the host.

~~~sh
ssh -nT -oBatchMode=yes -oStrictHostKeyChecking=yes -oUpdateHostKeys=no lab-atlas 'head -1 /proc/uptime'
~~~

In **Settings → Hosts → Add host**, enter a display name, `lab-atlas` as the SSH alias, a role and a filesystem path. Use `/` for the root filesystem or the actual mount point of a storage volume. Enter a resolvable hostname or IPv4 address separately for optional DNS and ping probes. A private SSH alias may have no DNS record.

- Enable **Read Tailscale peer status** to query an installed, signed-in Tailscale CLI. SSH can also use LAN addresses.
- Mark Proxmox hosts to exclude them from Pi totals. Monitoring covers Linux host metrics. VM inventory is still on the [roadmap](Docs/Roadmap.md).
- To start from a template, open **Settings → Data → Import settings** and choose [Examples/settings.json](Examples/settings.json). Replace or remove all four fictional aliases before applying. Import replaces the draft.

### Kubernetes and K3s

Use `kubectl config get-contexts -o name` to find your intended context. In **Settings → Hosts**, enter that exact context, or enable **K3s over SSH** if the first non-Proxmox host can run `k3s kubectl` without elevation. Leaving the context blank and K3s off disables Kubernetes.

Use a trusted read-only context. Inventory needs list access to nodes, pods, deployments and persistent volume claims. Events, container metrics, pod logs and kubelet volume statistics depend on separate permissions. Only enable volume statistics if your account already has appropriate access. NexusBar makes no role changes. Expand a namespace and pod to request up to 150 lines or 64 KiB of logs for a container.

### AI providers and HTTP checks

In **Settings → Services → Add endpoint**, choose the provider, enter the URL and optionally add a bearer token. NexusBar sends GET requests. It never starts inference to generate statistics.

| Provider | URL to enter | What NexusBar reads |
| --- | --- | --- |
| Ollama | Server base URL | `/api/tags` and, if available, `/api/ps` |
| llama.cpp | Server base URL | `/v1/models` and optional metrics |
| OpenAI-compatible | API base including `/v1` | `/models` relative to the API base |
| Nexus | Server base URL | `/api/status` for workers, models and recent timings |
| Custom | Exact JSON URL | [Example response](Examples/custom-status.json) or mappings such as `tokens=stats.tps,queue=queued` |
| Health | Exact service URL | HTTP success and round-trip time in **Network** |

**Discover from environment** reads explicit `OLLAMA_HOST`, `LLAMA_BASE_URL`, `OPENAI_BASE_URL`, `NEXUS_BASE_URL` and `NEXUS_WORKERS_FILE` values visible to the app. Review results before applying. Apps opened from Finder may receive a different environment than Terminal.

Tokens are stored in Keychain by endpoint ID and URL. Authentication requires HTTPS or loopback. Optional text metrics URLs are fetched without a bearer token. Keep secrets out of URLs, names and mappings. Choose **Forget token** before removing an endpoint if you want to delete its Keychain entry.

## Screenshots

These native dashboard views use the same fictional lab as the animated tour.

### MacBook

Use the metric picker and time range to compare the latest sample with earlier peaks. Hover over a chart for individual readings.

![MacBook dashboard showing local utilization, resource counters, history and CPU cores with simulated data](Docs/MacBook.png)

### Network

Select a machine or service to inspect its status. Lines show monitored connections and workload placement. A pulse marks a successful poll.

![Network dashboard showing four fictional hosts, an inference service, a pod and probe history with simulated data](Docs/Topology.png)

## Alerts, history and privacy

- **Settings → Alerts** controls notifications, recovery, thresholds, consecutive readings and cooldown. Incident replay covers the five minutes before detection through five minutes after recovery, subject to available history.
- **Settings → Data** controls retention. The default is 30 days. Use **Export all sources** under a dashboard chart to export the selected range as CSV or JSON.
- Configuration and SQLite history live in `~/Library/Application Support/NexusBar`. Settings exports omit Keychain tokens. They can still contain hostnames, private URLs and cluster contexts. Telemetry exports can contain workload names. Review files before sharing them.
- Reproduce issues with demo mode whenever possible. Keep real settings, SSH files, kubeconfigs, logs and telemetry out of commits and issue attachments.

## Development

The package selects Swift 6 mode on a Swift 6 toolchain and includes a Swift 5.8 compatibility manifest. The direct scripts also work with standalone Command Line Tools. The project is in early development. Availability of hardware counters and external APIs varies across systems.

| Command | Purpose |
| --- | --- |
| `./Scripts/test.sh` | Run native collector, parser, configuration, alert and SQLite checks. |
| `./Scripts/build.sh release` | Compile, package and verify `dist/NexusBar.app`. |
| `.build/NexusBar --probe` | Print a local hardware sample after building. |
| `./Scripts/benchmark.sh` | Measure a release build using a temporary database and default settings. |
| `./Scripts/media.sh` | Regenerate the README screenshots and GIF using the isolated demo. Requires FFmpeg for encoding. |
| `./Scripts/icon.sh` | Rebuild the ICNS file from the vector drawing. |

[Architecture](Docs/Architecture.md) · [Metric definitions](Docs/Metrics.md) · [Performance](Docs/Performance.md) · [Roadmap](Docs/Roadmap.md) · [Troubleshooting](Docs/Troubleshooting.md)
