# AgentLosingMetrics

**Means:** Prometheus refused samples from the agent on `host` in the last hour, and the agent does not retry
a refusal. Graphs have a gap, and alerts on these series were blind during it.

**Check** `docker compose logs alloy` for the status: `401` is a wrong ingest password, and drops **logs and
spans too**; `400` is samples too old, out of order past the 10-minute window, or with invalid labels, see
[SamplesRejected](SamplesRejected.md).

**Recover:** fix the cause. The gap stays.

**Not covered:** an unreachable stack is retried from the agent's WAL; what outlives the WAL is lost without
this counter moving. AgentNotReporting covers that time.
