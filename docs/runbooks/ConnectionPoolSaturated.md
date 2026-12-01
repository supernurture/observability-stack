# ConnectionPoolSaturated

**Means:** `service_name`'s pool `db_name` has had over 90% of its connections in use for 10 minutes.
Requests beyond it wait for a connection before any query runs.

**Check:** **Service overview** → *Database pools*: waits per second confirm requests are queueing.
Slow queries hold connections longer; *p95 latency by route* and its exemplars find them.

**Recover:** fix the slow queries first. Raise the service's `max_open_conns` only if the database has
room for the extra connections across every instance.
