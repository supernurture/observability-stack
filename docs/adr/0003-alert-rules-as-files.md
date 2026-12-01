# 0003: Alert rules as files, evaluated by Prometheus

**Decision:** rules live in `server/rules/` in Prometheus format, evaluated by Prometheus and routed by
Alertmanager; Grafana only displays them.

**Why:** a rule is reviewed in a PR and tested by `promtool test rules` in CI before it can page anyone.
Grafana-managed alerts are edited in the UI and have no offline test.

**Cost:** a rule change is a merge, a `git pull` on the server and `docker compose kill -s HUP prometheus`,
not a click.
