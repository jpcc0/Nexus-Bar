# NexusBar architecture

A single macOS 13+ accessory process owns the status item, transient panel and resizable dashboard. Both views observe one main-actor model. Sampling continues without mounted charts when the UI closes. Settings are local and explicit. Launch at login and notifications are opt-in.

## Data path

1. Independent asynchronous loops poll injected providers. Native snapshots use Mach, Darwin and IOKit. Remote probes run fixed read-only commands with system OpenSSH or kubectl, and use HTTP GET for configured APIs. Missing counters stay absent. Counter rates require two comparable monotonic samples.
2. Providers produce timestamped samples with a stable source, numeric metrics and optional detail. The main actor publishes bounded live state. Each provider owns its baselines. Cancellation invalidates old polling generations on configuration changes and wake.
3. A SQLite actor serializes writes, compacts history by time bucket, trims expired samples and protects incident windows. Charts and export read selected ranges asynchronously. Incident analysis describes concurrence, never causation.
4. Threshold state machines run per source and rule. Only live mode can send system notifications. The demonstration has separate state, storage and visible labeling.

## Trust boundaries

No embedded server, elevated collector, remote installation or cluster writes. Local OpenSSH owns host identities and keys. Only already trusted hosts can connect. Explicit Kubernetes context or control plane over SSH avoids silently reading the current context. Keep API tokens in the login Keychain. Exclude credentials, remote logs and subprocess output from telemetry. Treat configuration and trusted local SSH/kubeconfig files as sensitive. Validate mount paths and remote command arguments against narrow character sets before invocation.

## Extension points

Add collectors through the metric provider interface. Keep numeric identifiers stable for historical queries and use typed detail for inventory. Add a view and rule only where the readings have well-defined units. Separate provider errors from measured downtime and clear stale counters.
