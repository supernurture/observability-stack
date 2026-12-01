# observability-stack

Logs, metrics and traces for every system, on one server: Grafana, Loki, Tempo, Prometheus and
Alertmanager behind Caddy, fed by one Grafana Alloy agent on each host. Services follow
[the contract](docs/contract.md); nothing in the stack is configured per service.

```
 host (each)                                          stack server
┌─────────────────────────────────────┐              ┌───────────────────────────────────────┐
│ service ─────OTLP──────▶ agent      │  HTTPS, one  │ Caddy ─▶ Tempo       (traces)         │
│ service ─stdout/stderr─▶ (Alloy)    │──user per───▶│       ─▶ Loki        (logs)           │
│ /metrics ◀────scrape─────           │  host        │       ─▶ Prometheus  (metrics, rules) │
└─────────────────────────────────────┘              │              └─▶ Alertmanager         │
                                                     │       ─▶ Grafana                      │
                                                     └───────────────────────────────────────┘
```

## Layout

```
agent/              One per host: compose, Alloy config (traces, logs, metrics), host targets
server/             The stack: compose, Caddy, Loki, Tempo, Prometheus, Alertmanager, rules and tests, Grafana
local/              Env files and a test host's credentials, to run both on one machine
tests/              The stack, a reference service, checks that every signal arrives; the scripts; a full volume; agent limits
scripts/            add-host.sh (a host's credentials), data-volume.sh (a store's filesystem), image.sh, check-dashboards.py
docs/               The contract, onboarding, operations, a runbook per alert, decisions (adr/)
```

## Quickstart, on one machine

```bash
make local-up        # agent, then stack; Grafana at https://localhost:8443 (admin / local-admin-password)
make local-down      # keeps the data; make local-clean deletes it
```

The certificate is Caddy's own, so the browser warns once. Production differs only in its env files:
[deploy the stack](docs/operations.md#deploying-the-stack), then [an agent per host](docs/onboarding.md).

## Checks

| | |
| --- | --- |
| `make validate` | Every config as its component reads it: compose, Alloy, Loki, Tempo, Caddy, Prometheus, Alertmanager, rules with their tests, dashboards |
| `make test-scripts` | `data-volume.sh` alone, as root in a privileged container |
| `make e2e` | `data-volume.sh` as root; Loki and Tempo on a full volume; an overloaded or refused agent; then the stack and go-template from scratch, asserting logs, metrics, traces, exemplars, alerts, per-host auth, limits, the Docker API proxy, an agent outage, a restart, and that lost data pages |

CI runs both on every pull request to `main` or `development` and on every push to them; a review
workflow checks the code and the commit messages of pull requests to `main`. Make them required in the
branch protection of `main` and `development` ([how](docs/operations.md#ci-and-branch-protection)).

## What is where

- **Dashboards**: *Service overview* (any service by the contract) and *Stack health* (agents, ingest,
  disks, firing alerts), in `server/grafana/dashboards/`. Edit the JSON; the UI is read-only.
- **Alerts**: `server/rules/`, each with a [runbook](docs/runbooks/) and a test in `server/rules-tests/`.
  Where they are sent, and the Watchdog heartbeat: [operations](docs/operations.md#sending-alerts-somewhere).
- **Retention**: logs 30 days, traces 14, metrics 90 days or 20 GB; set in `server/.env`.
- **Limits**: every container has a CPU and memory cap, each store in production a fixed-size filesystem
  it cannot grow past ([data volumes](docs/operations.md#data-volumes)), and ingest is capped per component and per
  scrape target ([limits](docs/operations.md#limits)).

## Versions

Every image is pinned by tag and digest, and bumped by Dependabot after a week's cooldown, one
component per PR. Read the [upgrade steps](docs/operations.md#upgrading) before merging one.
