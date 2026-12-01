# Operations

## Deploying the stack

On the server, in this order: the server's own credentials, its agent (which creates the `observability`
network the stack joins), then the stack.

```bash
cd /opt/observability-stack
sudo scripts/data-volume.sh create loki 20G        # and tempo 10G, prometheus 25G: see Data volumes
scripts/add-host.sh <this-server>        # prints HOST_NAME and INGEST_PASSWORD for agent/.env
cp agent/.env.example agent/.env && chmod 600 agent/.env      # CENTRAL_URL and the printed lines
docker compose -f agent/compose.yaml up -d
cp server/.env.example server/.env && chmod 600 server/.env   # DOMAIN, PUBLIC_URL, TLS_ISSUER, password, *_DATA
docker compose -f server/compose.yaml up -d --wait
```

The agent retries until the stack answers. A host without a file in `server/proxy/users/` is refused:
with none at all, Caddy still starts and every push gets 401.

With `TLS_ISSUER` set to an email, Caddy gets a Let's Encrypt certificate for `DOMAIN`: the name must
resolve to the server and ports 80 and 443 must be open. With `internal`, Caddy signs its own; agents
then need `TLS_INSECURE_SKIP_VERIFY=true`, so keep that to private networks.

Only Caddy publishes ports. Everything on the `observability` network can reach Loki, Tempo and
Prometheus without the proxy's auth, so only trusted containers join it.

## Hosts and their credentials

Each host pushes as its own user, its `HOST_NAME`, with a password only it has
([ADR 0006](adr/0006-least-privilege-agents.md)):

| | On the stack | On the host |
| --- | --- | --- |
| Add | `scripts/add-host.sh <host>`, then reload Caddy | the printed lines into `agent/.env`, `docker compose up -d` |
| Rotate | delete `server/proxy/users/<host>.caddy`, `add-host.sh <host>` again, reload Caddy | stop the agent **first**; then the new password, `docker compose up -d` |
| Revoke | delete the file, reload Caddy | — |

Reload Caddy with `docker compose -f server/compose.yaml exec caddy caddy reload --config /etc/caddy/Caddyfile`.
A refused password is not retried: on a 401 the agent drops logs, metrics and spans at once. So stop it
first (`docker compose stop alloy`), rotate, then start it: logs wait in their files, while metrics and
traces have a gap for as long as it is stopped.

## Upgrading

One component per change, each its own PR (Dependabot opens them weekly, image tag and digest together):

1. Read the component's changelog for config changes; Loki and Tempo rename keys between minors.
2. `make validate`, then `make e2e`.
3. On the server: `git pull && docker compose up -d --wait`. Data volumes are kept.

`up -d` recreates a container whose image or compose entry changed, not one whose mounted config file
did. After editing `loki/`, `tempo/`, `prometheus/`, `alertmanager/` or `proxy/`, also
`docker compose restart <component>`. Rules: `docker compose kill -s HUP prometheus` rereads them.
Dashboards need nothing; Grafana rereads them every few seconds.

A tagged release (`v1.2.0`) is what hosts pin their agent to; tag after an agent change is merged.

## Limits

Every container has a CPU and memory cap in its compose file. The stack's total is about 5 CPUs and
5 GB, an agent's under 1 CPU and 600 MB; raise a cap where `docker stats` shows a component pinned at it.
Every other limit starts low and is raised when its alert fires for legitimate traffic:

| | Bounded by | Where |
| --- | --- | --- |
| Logs on disk | the `LOKI_DATA` volume (20 GB to start), and 30 days | `server/.env` |
| Traces on disk | the `TEMPO_DATA` volume (10 GB), and 14 days | `server/.env` |
| Metrics on disk | 90 days or `PROMETHEUS_RETENTION_SIZE` (20 GB), inside a 25 GB `PROMETHEUS_DATA` volume | `server/.env` |
| Log volume | 2 MB/s ingest, 1 MB/s per stream, 10,000 streams, 256 KB lines | `server/loki/config.yaml` |
| Trace volume | 5 MB/s ingest, 5 MB per trace | `server/tempo/config.yaml` |
| Metric series | 20,000 samples, 40 labels, 512-character values per scrape target | `agent/alloy/metrics.alloy` |
| Span metrics | 20,000 active series | `server/tempo/config.yaml` |
| Spans in an agent | 256 MiB for the whole agent, then refused; 1,000 queued batches, then dropped | `agent/alloy/traces.alloy` |

## Data volumes

Loki and Tempo cannot cap their own size, only their age, so each store gets a filesystem of its own
([ADR 0007](adr/0007-a-filesystem-per-store.md)): an ext4 image, loop-mounted from `/etc/fstab`. One that
fills stops that store alone; the server's disk, and the rest of the stack, are untouched.

```bash
sudo scripts/data-volume.sh create loki 20G      # once; prints the LOKI_DATA line for server/.env
sudo scripts/data-volume.sh grow loki 40G        # any time, online, no restart
scripts/data-volume.sh status                    # size and use of each
```

Start small and grow: `DiskFilling` warns at 80%, `DiskFillingFast` when a surge would fill one within a
day, `DiskAlmostFull` at 90%. What each store does when its volume is full, and how it recovers, is in
the [DiskAlmostFull runbook](runbooks/DiskAlmostFull.md); in short, Loki refuses and agents retry for
about an hour, Tempo keeps accepting and writes once there is room, Prometheus deletes its oldest data first.
Without `*_DATA` set, each store is a Docker volume on the server's disk: fine locally, uncapped in
production.

## Backup and restore

The state is seven Docker volumes: `loki-data`, `tempo-data`, `prometheus-data` (the signals),
`alertmanager-data` (silences), `grafana-data` (users, preferences), `caddy-data` (certificates) and
`caddy-config`. On a server `loki`, `tempo` and `prometheus` are the `*_DATA` directories instead. Outside
git there are also `server/.env`, `server/proxy/users/` (each host's credentials; losing them means
re-running `add-host.sh` for every host), `server/alertmanager/secrets/` and each host's `agent/.env`.
Dashboards, datasources and rules are in git.

```bash
cd /opt/observability-stack/server
docker compose stop loki tempo prometheus
sudo tar czf /backup/stores.tgz -C /var/lib/observability loki tempo prometheus
docker run --rm -v observability-stack_grafana-data:/v:ro -v /backup:/b alpine:3.22 tar czf /b/grafana-data.tgz -C /v .
docker compose start loki tempo prometheus
```

The other volumes go as `grafana-data` does. Restore is the reverse into an empty store, with the component
stopped. Pushes wait in the agents meanwhile, within their [limits](#limits). Not yet rehearsed.

## Sending alerts somewhere

`server/alertmanager/alertmanager.yml` has two receivers, neither with an integration yet:

- **`default`**, every alert: add the team's channel. Keep secrets in files under `server/alertmanager/secrets/`,
  mounted at `/etc/alertmanager/secrets`, never in git.
- **`heartbeat`**, the `Watchdog` alert every minute: point it at an outside dead man's switch
  (healthchecks.io, Better Stack, Cronitor) that pages when the pings stop. It is the only thing that
  notices the whole stack, or its server, going down.

```yaml
receivers:
  - name: default
    telegram_configs:
      - bot_token_file: /etc/alertmanager/secrets/telegram-token
        chat_id: -1001234567890
    # slack_configs:  [{api_url_file: /etc/alertmanager/secrets/slack-webhook, channel: "#alerts"}]
    # email_configs:  [{to: ops@example.com, smarthost: smtp.example.com:587, auth_username: alerts,
    #                   auth_password_file: /etc/alertmanager/secrets/smtp-password, from: alerts@example.com}]
  - name: heartbeat
    webhook_configs:
      - url_file: /etc/alertmanager/secrets/heartbeat-url
        send_resolved: false
```

Add the mount to `alertmanager` in `server/compose.yaml` (`./alertmanager/secrets:/etc/alertmanager/secrets:ro`),
then `make validate` and `docker compose up -d alertmanager`. A change to the file alone:
`docker compose kill -s HUP alertmanager`.

## CI and branch protection

`.github/workflows/ci.yml` runs `make validate` and `make e2e` on every pull request to `main` and
`development` and on every push to them; `review.yml` reviews code and commit messages on pull
requests to `main`. In GitHub → Settings → Branches, protect `main` and `development`: require a pull
request, and require the `validate` and `e2e` checks (and `review` on `main`) to pass before merging.

## Outgrowing one server

The filesystem storage is the limit: Loki and Tempo accept S3, and Prometheus gives way to Mimir. The
path is MinIO, or a cloud bucket, behind Loki's and Tempo's storage blocks, Mimir for Prometheus
([ADR 0005](adr/0005-prometheus-not-mimir.md)), then splitting them onto more hosts. Agents and the
contract stay as they are.
