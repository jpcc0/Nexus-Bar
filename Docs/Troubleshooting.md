# Troubleshooting

### No icon or app window

NexusBar runs as a menu bar accessory. Check the right side of the menu bar and temporarily reduce other status items if display space is limited. Launch with `open dist/NexusBar.app --args --dashboard` from the project after quitting other copies. Right-click the waveform to quit or refresh. The app requires a logged-in graphical macOS session. An isolated terminal without WindowServer or LaunchServices access can run `.build/NexusBar --probe` and tests but may reject app registration or report a missing executable even with a valid bundle. Verify with `codesign --verify --strict dist/NexusBar.app`.

### Compiler or launch errors

The direct scripts target the current Mac architecture and macOS 13. They require Apple's clang, swiftc and SDK. Swift Package Manager on older standalone Command Line Tools can fail to locate PlatformPath. Use `./Scripts/build.sh release`, or select an installed full Xcode for package builds. Open a normal Terminal in the project directory if the coding environment restricts app launch or writing to Developer. The project copy script will not overwrite an existing destination.

### Missing local metrics

A rate needs two good samples. Disk capacity and battery refresh at most every 30 seconds and process rankings at most every ten seconds. Unsupported registry fields and blocked kernel statistics stay blank. The app does not request administrator privileges to fill gaps. A transient spike during compilation is a real workload.

### Hosts stay unreachable

Check the configured SSH alias with the same signed-in account. Verify independently that its expected host key is already trusted. The following command reads only uptime.

~~~sh
ssh -nT -oBatchMode=yes -oStrictHostKeyChecking=yes -oUpdateHostKeys=no lab-atlas 'head -1 /proc/uptime'
~~~

A failure can indicate a missing identity, a locked key, an outdated host key, a disabled local network permission, a private route or a different shell environment. Resolve trust out of band. Do not disable verification. A connection can succeed while ping fails. Set a separate probe target for aliases. Retry intervals increase after failures. Refresh now resets baselines and backoff. The status item reports the last completed samples.

### Tailscale, kubectl or AI unavailable

Run `tailscale status --json` from your own session to check CLI availability. Do not share its private output. Older CLI wrappers may fail to read app preferences in a restricted environment. Use `kubectl config get-contexts -o name` to identify the intended context. The default desktop context is never selected automatically. A failed combined inventory read can mean a missing resource permission. Check read access before enabling metrics, logs or kubelet statistics. No role bindings are created.

For AI endpoints, verify the provider base versus exact URL distinction in the README. An HTML page responding with 200 is not a model inventory. An endpoint with HTTP 401 may need a bearer token. Enter it only in the secure field. If the service URL changes, the old token is not reused. Prefer HTTPS. Host certificate validation is never disabled.

### Notifications, storage and privacy

Enable notifications in the app and macOS System Settings. Check Login Items after enabling launch at login. The OS may require approval or a consistently signed installed copy. Use Console with subsystem `local.nexusbar.monitor` for collector state transitions. The app omits raw SSH output and authorization headers from logs. Local history is not encrypted separately. Use normal macOS account protections and review exported sources before sharing.

If configuration fails validation, the app uses defaults and displays a warning. Quit before backing up the Application Support folder, including its SQLite sidecars. Restore only files you trust. Removing a service does not remove its Keychain token. Use Forget token first.
