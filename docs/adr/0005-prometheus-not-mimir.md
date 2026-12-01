# 0005: Prometheus, not Mimir, for metrics

**Decision:** metrics go to one Prometheus, receiving remote writes from the agents and Tempo, with a
separate Alertmanager. It replaced Mimir before the first deploy.

**Why:** Mimir is built to scale out on object storage, and here it ran as one process on a local
volume, features unused. Prometheus does the same job in one server: remote-write
receiver, exemplar storage, an out-of-order window, the same rules and `promtool` tests. It also caps
its disk by size (`--storage.tsdb.retention.size`), which Mimir does not.

**Given up:** horizontal scale, object storage, multiple tenants. When one server stops being enough,
Mimir takes Prometheus's place: Caddy rewrites `/api/v1/write` to Mimir's `/api/v1/push`, and Tempo's
remote write and the Grafana datasource move to it. Agents, rules, dashboards and Alertmanager stay.
