# DiskAlmostFull

**Means:** under 10% free on `mountpoint` on `host` for 5 minutes. When a store's own volume fills, the rest
of the stack keeps running, and that store:

| Store | When its volume is full | Once there is room |
| --- | --- | --- |
| Loki | refuses pushes (500, "disk usage exceeded threshold, throttling writes" in its log); agents retry each refused batch for about an hour, then drop it | accepts again within seconds, no restart |
| Tempo | keeps accepting, holds traces in memory, logs "no space left on device"; assume those lost if it restarts or hits its memory cap first (not measured) | writes what it held; nothing lost |
| Prometheus | should not happen while its volume is larger than `PROMETHEUS_RETENTION_SIZE`: it deletes its oldest blocks first | — |

On an app host, the root filesystem filling breaks Docker and every service on it.

**Recover, now:** `sudo scripts/data-volume.sh grow <store> <bigger>`, online and immediate. Then find the
cause as in [DiskFilling](DiskFilling.md). Lowering retention also frees space, but only within hours.
