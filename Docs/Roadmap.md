# Development roadmap

| Milestone | Runnable acceptance check |
| --- | --- |
| 1. Mac | Open the accessory and dashboard, verify native counters and missing values. |
| 2. Nodes | Verify strict SSH sampling, Linux fixtures, partial aggregates and retry. |
| 3. Network and K3s | Inspect interfaces and topology, parse object lists, read bounded logs. |
| 4. History | Query SQLite ranges and exercise sustained alerts and recovery. |
| 5. AI | Validate model and metric decoding, service failures and endpoint settings. |
| 6. Investigation | Scrub incident windows and compare time-aligned sources. |
| 7. Release | Profile closed-panel overhead, check both appearances, build and sign a bundle. |

Before public distribution run field tests across different Linux hosts, validate RBAC and API schemas on the active deployments, verify the newest Swift 6 compiler and macOS releases, sign with a Developer ID and notarize. Later work may include a dedicated Proxmox API provider and per-VM inventory.
