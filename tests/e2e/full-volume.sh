#!/usr/bin/env bash
# What a full data volume does to Loki and Tempo, with the repo's configs on 64 MB tmpfs volumes:
# Loki refuses and recovers alone; Tempo accepts, holds traces in memory and writes them once it can.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
N=obs-e2e-full
C="docker run --rm --network $N curlimages/curl:8.11.1 -s"
failed=0
scripts_image() { "$ROOT/scripts/image.sh" "$1" "$ROOT/server/compose.yaml"; } # what the stack runs
check() { if eval "$2"; then echo "  PASS $1"; else echo "  FAIL $1"; failed=1; fi; }

cleanup() {
	docker rm -f $N-loki $N-tempo >/dev/null 2>&1 || true
	docker volume rm $N-loki $N-tempo >/dev/null 2>&1 || true
	docker network rm $N >/dev/null 2>&1 || true
}
trap cleanup EXIT
cleanup

volume() { docker volume create --driver local --opt type=tmpfs --opt device=tmpfs --opt o=size=64m,uid=10001,gid=10001 "$1" >/dev/null; }
fill() { docker run --rm -v "$1:/data" alpine:3.22 sh -c 'dd if=/dev/zero of=/data/fill bs=1M 2>/dev/null; true'; }
free() { docker run --rm -v "$1:/data" alpine:3.22 rm -f /data/fill; }
ready() { until [ "$($C -o /dev/null -w '%{http_code}' "$1/ready")" = 200 ]; do sleep 2; done; }

docker network create $N >/dev/null
volume $N-loki
volume $N-tempo
docker run -d --name $N-loki --network $N -v "$ROOT/server/loki/config.yaml:/etc/loki/config.yaml:ro" -v $N-loki:/loki \
	"$(scripts_image grafana/loki)" \
	-config.file=/etc/loki/config.yaml -config.expand-env=true >/dev/null
docker run -d --name $N-tempo --network $N -v "$ROOT/server/tempo/config.yaml:/etc/tempo.yaml:ro" -v $N-tempo:/var/tempo \
	"$(scripts_image grafana/tempo)" \
	-config.file=/etc/tempo.yaml -config.expand-env=true -target=all >/dev/null
ready $N-loki:3100
ready $N-tempo:3200

push_log() {
	$C -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' -X POST $N-loki:3100/loki/api/v1/push \
		-d "{\"streams\":[{\"stream\":{\"service_name\":\"probe\"},\"values\":[[\"$(date +%s%N)\",\"$1\"]]}]}"
}
logs() {
	$C -G $N-loki:3100/loki/api/v1/query_range --data-urlencode 'query={service_name="probe"}' --data-urlencode limit=100 |
		python3 -c 'import json,sys; print(" ".join(sorted(v[1] for s in json.load(sys.stdin)["data"]["result"] for v in s["values"])))'
}
push_span() {
	local now
	now=$(date +%s%N)
	$C -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' -X POST $N-tempo:4318/v1/traces -d \
		"{\"resourceSpans\":[{\"resource\":{\"attributes\":[{\"key\":\"service.name\",\"value\":{\"stringValue\":\"probe\"}}]},\"scopeSpans\":[{\"spans\":[{\"traceId\":\"$(printf '%032x' "$1")\",\"spanId\":\"00000000000000aa\",\"name\":\"probe\",\"kind\":2,\"startTimeUnixNano\":\"$((now - 1000000))\",\"endTimeUnixNano\":\"$now\"}]}]}]}"
}
trace() { $C -o /dev/null -w '%{http_code}' "$N-tempo:3200/api/v2/traces/$(printf '%032x' "$1")"; }

echo "== Loki on a full volume"
push_log before >/dev/null
fill $N-loki
push_log settle >/dev/null # the first push after filling may still land in an open buffer
sleep 2
codes=""
for i in 1 2 3; do codes="$codes$(push_log "full-$i") "; sleep 2; done
check "refuses pushes, so the agent keeps and retries them ($codes)" '[ "$codes" = "500 500 500 " ]'
check "stays ready and queryable" '[ "$($C -o /dev/null -w "%{http_code}" $N-loki:3100/ready)" = 200 ] && [[ " $(logs) " == *" before "* ]]'
free $N-loki
recovered=""
for _ in $(seq 1 15); do [ "$(push_log after)" = 204 ] && { recovered=yes; break; }; sleep 2; done
check "accepts pushes again once there is room, without a restart" '[ -n "$recovered" ] && [ "$(docker inspect --format "{{.RestartCount}}" $N-loki)" = 0 ]'
check "what it accepted is all there" '[[ " $(logs) " == *" before "* ]] && [[ " $(logs) " == *" after "* ]]'

echo "== Tempo on a full volume"
push_span 1 >/dev/null
fill $N-tempo
codes=""
for t in 2 3 4; do codes="$codes$(push_span $t) "; done
check "keeps accepting spans, held in memory ($codes)" '[ "$codes" = "200 200 200 " ]'
sleep 3
check "stays ready, and serves them while full" '[ "$($C -o /dev/null -w "%{http_code}" $N-tempo:3200/ready)" = 200 ] && [ "$(trace 3)" = 200 ]'
nospace=""
for _ in $(seq 1 15); do docker logs $N-tempo 2>&1 | grep -q "no space left on device" && { nospace=yes; break; }; sleep 3; done
check "logs the failed writes at its next flush, which is how the runbook spots it" '[ -n "$nospace" ]'
free $N-tempo
sleep 30 # the live store retries its writes
docker restart $N-tempo >/dev/null
ready $N-tempo:3200
sleep 5
check "writes them once there is room: they survive a restart" '[ "$(trace 1)$(trace 2)$(trace 3)$(trace 4)" = 200200200200 ]'

exit $failed
