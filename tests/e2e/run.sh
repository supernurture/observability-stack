#!/usr/bin/env bash
# End-to-end: the volume script and a full volume first, then the agent and the stack as local/ runs them
# with go-template as the reference service, and check.py asserting every signal arrived. Leaves nothing behind.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
cd "$ROOT"
E2E="docker compose -p obs-e2e-apps -f tests/e2e/compose.yaml"
CURL="docker run --rm --network observability curlimages/curl:8.11.1 -s"
export AGENT_PROJECT=obs-e2e-agent SERVER_PROJECT=obs-e2e-stack
export HOST_LOG_DIR="$ROOT/agent/local-logs"

# A copy: the last scenario revokes the local host, which must never touch the repo's file.
INGEST_USERS_DIR=$(mktemp -d)
export INGEST_USERS_DIR
cp local/ingest-users/local.caddy "$INGEST_USERS_DIR/"
chmod -R a+rX "$INGEST_USERS_DIR"

cleanup() {
	echo "== cleanup"
	docker rm -f obs-e2e-oneshot >/dev/null 2>&1 || true
	rm -f agent/targets/e2e-host-service.json
	[ -z "$INGEST_USERS_DIR" ] || { rm -f "$INGEST_USERS_DIR"/*.caddy "$INGEST_USERS_DIR"/*.away && rmdir "$INGEST_USERS_DIR"; }
	$E2E down -v --remove-orphans >/dev/null 2>&1 || true
	make -s local-clean >/dev/null 2>&1 || true
	# The services wrote these as another user; a container can remove them.
	docker run --rm -v "$HOST_LOG_DIR:/logs" alpine:3.22 find /logs -mindepth 1 -delete || true
}
trap cleanup EXIT

traffic() { # $1 trace id for the traced requests
	for host in api:8080 files:8080; do
		$CURL -o /dev/null "$host/health"
		$CURL -o /dev/null "$host/example/visits" -H "traceparent: 00-$1-b7ad6b7169203331-01"
		$CURL -o /dev/null -X POST "$host/example/notes" -H 'Content-Type: application/json' \
			-H "traceparent: 00-$1-c7ad6b7169203331-01" -d '{"title":"e2e","body":"from the e2e test"}'
		$CURL -o /dev/null -X POST "$host/example/notes" -H 'Content-Type: application/json' -d '{"title":""}'
		$CURL -o /dev/null "$host/no-such-route"
	done
}

echo "== scripts/data-volume.sh, as root on a server"
tests/scripts/data-volume.test.sh
echo "== a full data volume, Loki and Tempo alone"
tests/e2e/full-volume.sh
echo "== an agent overloaded, backed up, and refused"
tests/e2e/agent-limits.sh

echo "== up: agent, stack, reference service"
make -s local-up
$E2E up -d --build --wait --quiet-pull
# A host service without JSON logs or a service name of its own: its directory names it.
mkdir -p "$HOST_LOG_DIR/e2e-legacy"
echo 'plain text line' >"$HOST_LOG_DIR/e2e-legacy/app.log"

# A host service's target file, written while the agent runs: it must be picked up without a restart.
echo '[{"targets": ["api:9464"], "labels": {"service_name": "e2e-host-service"}}]' > agent/targets/e2e-host-service.json

echo "== traffic"
traffic 0af7651916cd43dd8448eb211c80319c
# Exits at once with one JSON line: discovery through the Docker API would never see it running.
docker run --name obs-e2e-oneshot --network observability --label observability.service_name=e2e-oneshot \
	--log-driver json-file --log-opt 'labels-regex=^observability\.' --entrypoint sh curlimages/curl:8.11.1 \
	-c 'echo "{\"level\":\"ERROR\",\"message\":\"start failed\",\"application_name\":\"e2e-oneshot\"}"'
sleep 30

python3 -I tests/e2e/check.py main

echo "== a host added, then revoked, the way docs/operations.md says"
reload_caddy() {
	docker compose -p "$SERVER_PROJECT" -f server/compose.yaml --env-file local/server.env \
		exec -T caddy caddy reload --config /etc/caddy/Caddyfile >/dev/null 2>&1
}
E2E_HOST_PASSWORD=$(scripts/add-host.sh e2e-host "$INGEST_USERS_DIR" | sed -n 's/^  INGEST_PASSWORD=//p')
export E2E_HOST_PASSWORD
reload_caddy
python3 -I tests/e2e/check.py host-added
rm "$INGEST_USERS_DIR"/e2e-host.caddy
reload_caddy
python3 -I tests/e2e/check.py host-revoked

echo "== agent down for 20s"
docker compose -p "$AGENT_PROJECT" -f agent/compose.yaml --env-file local/agent.env stop alloy
traffic 1af7651916cd43dd8448eb211c80319c
sleep 20
docker compose -p "$AGENT_PROJECT" -f agent/compose.yaml --env-file local/agent.env start alloy
python3 -I tests/e2e/check.py outage

echo "== restart Loki, Tempo, Prometheus"
docker compose -p "$SERVER_PROJECT" -f server/compose.yaml --env-file local/server.env restart loki tempo prometheus
until [ "$($CURL -o /dev/null -w '%{http_code}' prometheus:9090/-/ready)" = 200 ]; do sleep 2; done
python3 -I tests/e2e/check.py restart

echo "== the host's credentials gone for 45s, then back: what was lost must page"
mv "$INGEST_USERS_DIR/local.caddy" "$INGEST_USERS_DIR/local.away"
reload_caddy
for _ in 1 2 3; do
	traffic 2af7651916cd43dd8448eb211c80319c
	sleep 10
done
mv "$INGEST_USERS_DIR/local.away" "$INGEST_USERS_DIR/local.caddy"
reload_caddy
python3 -I tests/e2e/check.py losses
