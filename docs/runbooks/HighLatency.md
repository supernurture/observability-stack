# HighLatency

**Means:** the slowest 5% of `service_name`'s requests in `env` have taken over 1s for 10 minutes, at more
than 0.1 requests a second.

**Check:**
1. **Service overview** → *p95 latency by route*: click a dot (an exemplar) to open a slow trace.
2. In the trace, the longest span is the cause: a query, an upstream call, or the handler itself.
3. *Database pools*: in use near max, or any waits, means requests queue for a connection.

**Recover:** fix the slow dependency; raise the pool size if it is saturated
([ConnectionPoolSaturated](ConnectionPoolSaturated.md)).
