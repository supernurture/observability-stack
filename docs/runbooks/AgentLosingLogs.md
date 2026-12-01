# AgentLosingLogs

**Means:** the agent on `host` dropped log lines in the last hour. They are gone from Loki; the alert clears
an hour after the last one. After a stack outage it fires late, once the agent's counters arrive.

**Check** `sum by (reason) (increase(loki_write_dropped_entries_total{host="<host>"}[1h]))`:
- `ingester_error`: refused, or unreachable past about an hour of retries. `docker compose logs alloy` has
  the status: `401` is a wrong ingest password, dropped **at once** and with metrics and spans too; `400`
  is usually lines too old or out of Loki's limits; `5xx` is Loki itself, see
  [DiskAlmostFull](DiskAlmostFull.md).
- `rate_limited`, `stream_limited`: a service over Loki's limits for longer than the retries, see [LogsDiscarded](LogsDiscarded.md).
- `batch_too_large`, `queue_is_full`: a burst bigger than the agent can send.

**Recover:** fix the cause. The lines may still be in Docker's or the service's own files on the host.

**Not covered:** lines a file rotated away before the agent read them; nothing counts those.
