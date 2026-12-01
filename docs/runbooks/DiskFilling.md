# DiskFilling

**Means:** under 20% free on `mountpoint` on `host` for 15 minutes. Nothing is lost yet; this is the time
to act before [DiskAlmostFull](DiskAlmostFull.md).

**Check:** which store it is. On the stack's server each has its own filesystem under
`/var/lib/observability/` ([data volumes](../operations.md#data-volumes)); `scripts/data-volume.sh status`
lists them. *Stack health* shows whether ingest grew or retention is simply longer than the volume holds.

**Recover**, by what the cause is:
- Legitimate growth: `sudo scripts/data-volume.sh grow <store> <bigger>`, online, no restart.
- One service flooding: find it (`sum by (service_name) (rate({host=~".+"}[5m]))` for logs) and fix it.
- Retention too long for the volume: lower `*_RETENTION` in `server/.env`, `docker compose up -d`.
