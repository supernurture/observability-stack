# AgentRefusingSpans

**Means:** the agent on `host` is at its memory limit and answers services 503. Their SDKs retry, about a
minute by default, then drop the spans. It is not only about traces: the limiter measures the whole
agent, so a burst of logs or metrics trips it too.

**Check:** `go_memstats_heap_inuse_bytes{job="alloy", host="<host>"}`, then what grew: spans
(`otelcol_receiver_accepted_spans_total`), log lines, or scraped samples.

**Recover:** lower the busy service's trace sampling, or stop the flood at its source. For legitimate load
raise together: `limit` in `agent/alloy/traces.alloy`, and `GOMEMLIMIT` (below 80% of it) and `mem_limit`
(well above it) in `agent/compose.yaml`.
