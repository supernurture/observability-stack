# DiskFillingFast

**Means:** `mountpoint` on `host` is under half free and, at its last 6 hours' rate, runs out within a day:
a surge, not slow growth.

**Check:** *Stack health* → ingest panels, for the store whose volume it is; for logs,
`topk(5, sum by (service_name) (rate({host=~".+"}[1h])))` names the service. A deploy or an incident
around when the slope changed is the usual cause.

**Recover:** stop the surge at its source. If it is legitimate, grow the volume now
(`sudo scripts/data-volume.sh grow <store> <bigger>`) rather than when it is full.
