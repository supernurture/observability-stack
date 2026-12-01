# AgentLosingSpans

**Means:** the agent on `host` dropped spans in the last hour. They are gone; the alert clears an hour after
the last one. After a stack outage it fires late, once the agent's counters arrive.

**Check** which counter moved:
- `otelcol_exporter_enqueue_failed_spans_total`: the queue was full, see
  [AgentSpanQueueFilling](AgentSpanQueueFilling.md).
- `otelcol_exporter_send_failed_spans_total` with `error_permanent="true"`: the stack refused them, and
  `error_type` says why. `Unauthenticated` is a wrong ingest password, and drops [logs](AgentLosingLogs.md) and
  [metrics](AgentLosingMetrics.md) too.
- the same with `error_permanent="false"`: the stack was unreachable for longer than the retry window.

**Recover:** fix the cause; check the password first, since it costs every signal at once.
