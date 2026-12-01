# LogsDiscarded

**Means:** Loki is rejecting log lines; `reason` says why. Rate limits (429) only delay them, agents retry for
about an hour; every other reason loses them at once.

**Check the reason:**
- `rate_limited`, `stream_limit`: a service logs far more than usual; find it on the Stack health
  dashboard, or `sum by (service_name) (rate({host=~".+"}[5m]))`.
- `line_too_long`: one line over Loki's size limit, usually a dumped payload.
- `greater_than_max_sample_age`: an agent delivering a backlog older than a week.

**Recover:** fix the service. Raise `ingestion_rate_mb` in `server/loki/config.yaml` only if the volume is
legitimate.
