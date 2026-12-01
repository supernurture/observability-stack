#!/usr/bin/env bash
# What the agent does with spans it cannot take or deliver, with the repo's config and one limit lowered per
# case. Each ends on the counter its alert reads, from the exporter the agent scrapes itself through.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
N=obs-e2e-limits
ALLOY=$("$ROOT/scripts/image.sh" grafana/alloy "$ROOT/agent/compose.yaml")
CADDY=$("$ROOT/scripts/image.sh" caddy "$ROOT/server/compose.yaml")
D=$(mktemp -d)
failed=0
check() { if eval "$2"; then echo "  PASS $1"; else echo "  FAIL $1"; failed=1; fi; }
cleanup() {
	docker rm -f $N-agent $N-401 $N-429 >/dev/null 2>&1 || true
	docker network rm $N >/dev/null 2>&1 || true
}
trap 'cleanup; find "$D" -mindepth 1 -delete; rmdir "$D"' EXIT
cleanup
docker network create $N >/dev/null
for code in 401 429; do docker run -d --name $N-$code --network $N "$CADDY" caddy respond --listen :8080 --status $code >/dev/null; done
mkdir -p "$D/alloy" "$D/logs/app"
echo '{"level":"INFO","message":"m","application_name":"app"}' >"$D/logs/app/a.log"

agent() { # $1 central URL, $2 sed script that must change traces.alloy, or empty
	docker rm -f $N-agent >/dev/null 2>&1 || true
	cp "$ROOT"/agent/alloy/*.alloy "$D/alloy/"
	if [ -n "$2" ]; then
		sed -i "$2" "$D/alloy/traces.alloy"
		if cmp -s "$D/alloy/traces.alloy" "$ROOT/agent/alloy/traces.alloy"; then echo "  FAIL the override no longer matches traces.alloy"; exit 1; fi
	fi
	chmod -R a+rX "$D"
	docker run -d --name $N-agent --network $N --memory 512m -e GOMEMLIMIT=200MiB -e CENTRAL_URL="$1" -e HOST_NAME=h -e ENV=e \
		-e INGEST_PASSWORD=x -v "$D/alloy:/etc/alloy:ro" -v "$D/logs:/var/log/apps:ro" -v /proc:/host/proc:ro -v /sys:/host/sys:ro \
		"$ALLOY" run /etc/alloy --server.http.listen-addr=0.0.0.0:12345 >/dev/null
	for _ in $(seq 1 30); do curl_in -o /dev/null localhost:12345/-/ready && break; sleep 1; done
	sleep 3 # the limiter's first measurement
}
curl_in() { docker run --rm --network container:$N-agent curlimages/curl:8.11.1 -sf "$@"; }
push() { # $1 count; prints the distinct status codes
	docker run --rm --network container:$N-agent --entrypoint sh curlimages/curl:8.11.1 -c '
		B="{\"resourceSpans\":[{\"scopeSpans\":[{\"spans\":[{\"traceId\":\"5b8efff798038103d269b633813fc60c\",\"spanId\":\"eee19b7ec3c1b174\",\"name\":\"x\",\"kind\":2,\"startTimeUnixNano\":\"1\",\"endTimeUnixNano\":\"2\"}]}]}]}"
		for i in $(seq 1 '"$1"'); do curl -s -o /dev/null -w "%{http_code}\n" -H "Content-Type: application/json" -d "$B" localhost:4318/v1/traces; sleep 0.4; done' | sort -u | tr '\n' ' '
}
now() { # sum of a metric's series matching $2, as an integer
	curl_in localhost:12345/api/v0/component/prometheus.exporter.self.agent/metrics | awk -v m="$1" -v s="${2:-}" 'index($0, m "{") == 1 && index($0, s) { t += $NF } END { printf "%d", t }'
}
counter() { # the same, waiting for it to be above zero
	local v=0
	for _ in $(seq 1 30); do
		v=$(now "$@")
		[ "$v" -gt 0 ] && break
		sleep 2
	done
	echo "$v"
}

echo "== over its memory limit"
agent http://127.0.0.1:1 's/limit  *= "256MiB"/limit = "1MiB"/'
codes=$(push 3)
check "refuses with 503, which SDKs retry ($codes)" '[ "$codes" = "503 " ]'
check "AgentRefusingSpans: counted" '[ "$(counter otelcol_processor_memory_limiter_refused_spans_total)" -ge 3 ]'

echo "== stack unreachable, queue full"
agent http://127.0.0.1:1 's/max_elapsed_time = "1h"/max_elapsed_time = "1h"\n\t}\n\n\tsending_queue {\n\t\tqueue_size    = 2\n\t\tnum_consumers = 1/'
codes=$(push 20)
check "still answers 200, so services do not retry ($codes)" '[ "$codes" = "200 " ]'
check "AgentSpanQueueFilling: the queue reads full" '[ "$(counter otelcol_exporter_queue_size "data_type=\"traces\"")" = 2 ]'
check "AgentLosingSpans: the dropped spans are counted" '[ "$(counter otelcol_exporter_enqueue_failed_spans_total)" -ge 10 ]'

echo "== rate limited by the stack (429)"
agent http://$N-429:8080 ''
push 1 >/dev/null
check "spans wait in the queue" '[ "$(counter otelcol_exporter_queue_size "data_type=\"traces\"")" -ge 1 ]'
check "log lines are retried" '[ "$(counter loki_write_batch_retries_total)" -ge 1 ]'
check "samples are retried" '[ "$(counter prometheus_remote_storage_samples_retried_total)" -ge 1 ]'
check "nothing is lost" '[ "$(now loki_write_dropped_entries_total)$(now prometheus_remote_storage_samples_failed_total)$(now otelcol_exporter_send_failed_spans_total)" = 000 ]'

echo "== refused by the stack (401)"
agent http://$N-401:8080 ''
push 1 >/dev/null
check "AgentLosingSpans: spans dropped, as a permanent error" '[ "$(counter otelcol_exporter_send_failed_spans_total "error_permanent=\"true\"")" -ge 1 ]'
check "log lines dropped, not retried" '[ "$(counter loki_write_dropped_entries_total "reason=\"ingester_error\"")" -ge 1 ]'
check "samples dropped, not retried" '[ "$(counter prometheus_remote_storage_samples_failed_total)" -ge 1 ]'

exit $failed
