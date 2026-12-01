# Onboarding

## A new host

Every host that runs services gets one agent, the stack's own host included, and its own ingest
credentials, so one host can be revoked without touching the others.

On the stack's server:

```bash
cd /opt/observability-stack
scripts/add-host.sh app-01                  # prints HOST_NAME and INGEST_PASSWORD for app-01
docker compose -f server/compose.yaml exec caddy caddy reload --config /etc/caddy/Caddyfile
```

On the new host:

```bash
git clone <this repo> /opt/observability-stack && cd /opt/observability-stack/agent
cp .env.example .env && chmod 600 .env   # CENTRAL_URL, and the two lines add-host.sh printed
docker compose up -d
```

It needs Docker's json-file log driver (the default) and read access to `/var/lib/docker/containers`.
Within a minute the host shows on the **Stack health** dashboard; from then on, an agent that stops
fires `AgentNotReporting`.

To pin the host to a release: `git checkout v1.2.0` before `docker compose up -d`.

## A new service in a container

1. Follow [the contract](contract.md): the labels, the logging options, the `observability` network.
2. Point its OTLP exporter at `http://agent:4318`.
3. `docker compose up -d`. Nothing changes on the agent or the stack.

It appears in the **Service overview** dashboard's service list once it has served a request.

## A new service on the host

1. Write its logs as JSON lines to `$HOST_LOG_DIR/<service>/*.log`.
2. Send OTLP to `http://localhost:4318`.
3. List its metrics endpoint in `agent/targets/<service>.json` ([format](../agent/targets/README.md)).

The agent rereads `targets/` every 30 seconds; no restart.

## Checking it worked

- **Logs**: `{service_name="<service>"}` in Explore → Loki.
- **Metrics**: `up{service_name="<service>"}` is `1` in Explore → Prometheus.
- **Traces**: search `{resource.service.name="<service>"}` in Explore → Tempo.

If one is missing, `docker compose logs alloy` names the failing component, and the agent's UI at
`http://localhost:12345` on the host shows each component's health.
