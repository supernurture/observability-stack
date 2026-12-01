# TargetDown

**Means:** the agent on `host` has failed to scrape `instance` (`job` is the service) for 5 minutes.
The service may be down, or only its metrics port.

**Check:**
1. Is the container running? `docker ps --filter name=<instance>`.
2. Is it on the `observability` network, with `observability.metrics_port` the port `/metrics` listens on?
3. The agent's UI (`http://localhost:12345` on the host) shows the scrape error for the target.
   "sample limit exceeded" or "label limit" means the service exports an unbounded label; see the
   [contract](../contract.md#metrics).

**Recover:** fix the service or its labels; the alert resolves at the next successful scrape.
