# SpansDiscarded

**Means:** Tempo is rejecting spans; `reason` says why. A rate limit (429) only delays them while the agent has
queue room ([AgentSpanQueueFilling](AgentSpanQueueFilling.md)); every other reason loses them.

**Check the reason:**
- `rate_limited`: more span bytes than `overrides.defaults.ingestion.rate_limit_bytes`; lower the
  service's `sample_ratio`.
- `trace_too_large`: one trace past `max_bytes_per_trace`, usually a loop that spans every iteration.

**Recover:** fix the service's sampling or instrumentation; raise the limits in `server/tempo/config.yaml`
only for legitimate growth.
