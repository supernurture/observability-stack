# SamplesRejected

**Means:** Prometheus is refusing remote writes, from agents or Tempo. A 4xx loses the batch's
samples at once; a 429 or 5xx is retried, so they are late.

**Check:** `sum by (code) (rate(prometheus_http_requests_total{handler="/api/v1/write"}[5m]))` and
Prometheus's log (`{service_name="prometheus", level="warn"}` in Loki):
- `400` with "out of order" or "too old": an agent replaying after an outage beyond the 10-minute
  out-of-order window. It stops once the backlog is through.
- `400` with invalid labels: a target exporting names Prometheus cannot store; fix the exporter.
- `5xx`: Prometheus itself is struggling, usually memory; `docker stats` shows it against its cap.

**Recover:** fix the sender; raise `mem_limit` for Prometheus if it is pinned at its cap.
