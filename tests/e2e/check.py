"""Assert what the e2e run should have produced, asking through Grafana so its datasources are tested too.

Usage: check.py <phase>: main, host-added, host-revoked, outage, restart or losses. Prints PASS/FAIL per check, exits
1 on any FAIL.
"""
import base64
import datetime
import json
import os
import ssl
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

GRAFANA = "https://localhost:8443"
ADMIN = ("admin", "local-admin-password")
INGEST = ("local", "local-ingest-password")  # the host name is the ingest user
AGENT_PROJECT = os.environ.get("AGENT_PROJECT", "obs-e2e-agent")
SERVER_PROJECT = os.environ.get("SERVER_PROJECT", "obs-e2e-stack")
TRACE_MAIN = "0af7651916cd43dd8448eb211c80319c"
TRACE_OUTAGE = "1af7651916cd43dd8448eb211c80319c"
TLS = ssl.create_default_context()
TLS.check_hostname = False
TLS.verify_mode = ssl.CERT_NONE  # Caddy's internal CA

results = []
sys.stdout.reconfigure(line_buffering=True)  # progress shows as it happens, also when piped to a file


def request(path, auth=ADMIN, method="GET", body=None, headers=None):
    req = urllib.request.Request(GRAFANA + path, method=method, data=body, headers=headers or {})
    if auth:
        token = base64.b64encode(f"{auth[0]}:{auth[1]}".encode()).decode()
        req.add_header("Authorization", "Basic " + token)
    try:
        with urllib.request.urlopen(req, context=TLS, timeout=30) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as err:
        return err.code, err.read()


def get_json(path, **params):
    query = ("?" + urllib.parse.urlencode(params)) if params else ""
    status, body = request(path + query)
    return status, (json.loads(body) if body and body[:1] in b"{[" else {})


def check(name, ok, detail=""):
    ok = bool(ok)  # callers pass query results; any non-empty one passes
    results.append(ok)
    print(f"  {'PASS' if ok else 'FAIL'} {name}" + (f"  ({detail})" if detail and not ok else ""))


def eventually(fn, timeout=90, every=5):
    """Retries fn until it returns a truthy value or the timeout passes; returns the last value."""
    deadline = time.time() + timeout
    while True:
        value = fn()
        if value or time.time() > deadline:
            return value
        time.sleep(every)


def loki(query, minutes=30):
    now = int(time.time() * 1e9)
    _, data = get_json("/api/datasources/proxy/uid/loki/loki/api/v1/query_range", query=query,
                       start=now - minutes * 60 * 10**9, end=now, limit=1000, direction="forward")
    return data.get("data", {}).get("result", [])


def loki_lines(query, minutes=30):
    return [(stream["stream"], ts, line) for stream in loki(query, minutes) for ts, line in stream["values"]]


def prom(query):
    _, data = get_json("/api/datasources/proxy/uid/prometheus/api/v1/query", query=query)
    return data.get("data", {}).get("result", [])


def trace(trace_id):
    status, data = get_json(f"/api/datasources/proxy/uid/tempo/api/v2/traces/{trace_id}")
    return data if status == 200 else None


def span_names(data):
    batches = (data or {}).get("trace", data or {}).get("resourceSpans", []) or (data or {}).get("batches", [])
    return {span["name"] for batch in batches for scope in batch.get("scopeSpans", []) for span in scope["spans"]}


def resource_attr(data, key):
    batches = (data or {}).get("trace", data or {}).get("resourceSpans", []) or (data or {}).get("batches", [])
    for batch in batches:
        for attr in batch["resource"]["attributes"]:
            if attr["key"] == key:
                return next(iter(attr["value"].values()))
    return None


def phase_main():
    print("== Grafana and the proxy")
    check("anonymous API access is refused", request("/api/search", auth=None)[0] == 401)
    for uid in ("prometheus", "loki", "tempo"):
        status, data = get_json(f"/api/datasources/uid/{uid}/health")
        check(f"datasource {uid} is healthy", status == 200 and data.get("status") == "OK", data.get("message", status))
    # The Alertmanager datasource has no health check; the alert check below goes through it.
    check("datasource alertmanager is provisioned", get_json("/api/datasources/uid/alertmanager")[0] == 200)
    grafana_log = subprocess.run(["docker", "compose", "-p", SERVER_PROJECT, "--env-file", "local/server.env", "-f",
                                  "server/compose.yaml", "logs", "--no-log-prefix", "grafana"],
                                 capture_output=True, text=True, check=True).stdout
    check("Grafana runs only the plugins its pinned image holds",
          "Plugin registered" in grafana_log and "Downloaded and extracted" not in grafana_log)
    _, boards = get_json("/api/search", type="dash-db")
    check("both dashboards are provisioned",
          {b["uid"] for b in boards} >= {"service-overview", "stack-health"}, [b["uid"] for b in boards])
    for path in ("/loki/api/v1/push", "/api/v1/write", "/otlp/v1/traces"):
        no_auth = request(path, auth=None, method="POST", body=b"{}")[0]
        wrong = request(path, auth=("local", "wrong"), method="POST", body=b"{}")[0]
        # The right password under a host with no file of its own: credentials are per host.
        other = request(path, auth=("app-01", INGEST[1]), method="POST", body=b"{}")[0]
        right = request(path, auth=INGEST, method="POST", body=b"{}")[0]
        check(f"{path} refuses no, wrong and another host's credentials", (no_auth, wrong, other) == (401, 401, 401),
              f"{no_auth}/{wrong}/{other}")
        check(f"{path} lets the host's own credentials through", right != 401, right)

    print("== Containers and limits")
    for project, expected in ((SERVER_PROJECT, 6), (AGENT_PROJECT, 2)):
        rows = subprocess.run(["docker", "ps", "-a", "--filter", f"label=com.docker.compose.project={project}",
                               "--format", "{{.Names}} {{.State}}"], capture_output=True, text=True,
                              check=True).stdout.split("\n")
        rows = [row.split() for row in rows if row]
        names = [name for name, _ in rows]
        restarts = subprocess.run(["docker", "inspect", "--format", "{{.Name}} {{.RestartCount}}"] + names,
                                  capture_output=True, text=True).stdout.split()
        # A crash-looping container counts restarts; one that died at start is no longer "running".
        down = [name for name, state in rows if state != "running"] + [
            restarts[i] for i in range(0, len(restarts), 2) if restarts[i + 1] != "0"]
        check(f"all {expected} {project} containers run, none restarted", len(rows) == expected and not down,
              down or len(rows))
    _, flags = get_json("/api/datasources/proxy/uid/prometheus/api/v1/status/flags")
    flags = flags.get("data", {})
    check("Prometheus caps its storage by size and time",
          # Prometheus reports PROMETHEUS_RETENTION_SIZE=2GB in binary units.
          flags.get("storage.tsdb.retention.size") == "2GiB" and flags.get("storage.tsdb.retention.time") == "2d",
          {k: flags.get(k) for k in ("storage.tsdb.retention.size", "storage.tsdb.retention.time")})
    for project in (SERVER_PROJECT, AGENT_PROJECT):
        ids = subprocess.run(["docker", "ps", "-q", "--filter", f"label=com.docker.compose.project={project}"],
                             capture_output=True, text=True, check=True).stdout.split()
        out = subprocess.run(["docker", "inspect", "--format",
                              "{{.Name}} {{.HostConfig.NanoCpus}} {{.HostConfig.Memory}}"] + ids,
                             capture_output=True, text=True, check=True).stdout.split("\n")
        unbounded = [line.split()[0] for line in out if line and ("0" in line.split()[1:])]
        check(f"every {project} container has a CPU and memory limit", ids and not unbounded, unbounded)
    proxy_net = f"{AGENT_PROJECT}_docker-api"

    def through_proxy(method, path):
        out = subprocess.run(["docker", "run", "--rm", "--network", proxy_net, "curlimages/curl:8.11.1", "-s",
                              "-o", "/dev/null", "-w", "%{http_code}", "-X", method,
                              f"http://docker-proxy:2375{path}"], capture_output=True, text=True)
        return out.stdout
    reads = (through_proxy("GET", "/containers/json"), through_proxy("GET", "/networks"))
    writes = (through_proxy("POST", "/containers/create"), through_proxy("GET", "/images/json"),
              through_proxy("DELETE", "/containers/x"))
    check("the Docker API proxy lets the agent list containers and networks", reads == ("200", "200"), reads)
    check("the Docker API proxy refuses writes and every other endpoint", all(code == "403" for code in writes), writes)

    print("== Logs")
    api = eventually(lambda: loki_lines('{service_name="e2e-api", host="local", env="development"}'))
    check("container logs arrive, labelled service_name, host and env", len(api) > 5, len(api))
    check("level is a label", any(labels.get("level") == "INFO" for labels, _, _ in api))
    # Two requests share the trace: visits' access line, then the note's own line and its access line.
    linked = loki_lines('{service_name="e2e-api"} | trace_id="%s"' % TRACE_MAIN)
    check("a traced request's lines carry its trace_id as metadata", len(linked) == 3, len(linked))
    drifts = []
    for _, ts, line in api:
        if line.startswith("{"):
            stamp = json.loads(line)["timestamp"]
            logged = datetime.datetime.strptime(stamp, "%Y-%m-%dT%H:%M:%S.%f%z").timestamp()
            drifts.append(abs(int(ts) / 1e9 - logged))
    check("the line's own +0700 timestamp is used", drifts and max(drifts) < 0.001,
          f"max drift {max(drifts or [0]):.3f}s")
    for svc in ("e2e-api", "e2e-files"):
        warn = eventually(lambda: loki_lines('{service_name="%s", level="WARN"} |= "not encrypted"' % svc))
        check(f"{svc}: standard-log notices arrive as JSON WARNs", len(warn) == 2, len(warn))
    files = loki_lines('{service_name="e2e-files"} |= "\\"path\\":\\"/example/visits\\""')
    check("file logs arrive under the line's application_name", len(files) >= 1, len(files))
    legacy = eventually(lambda: loki_lines('{service_name="e2e-legacy", host="local"}'))
    check("a plain-text host file is named after its directory", [line for _, _, line in legacy] == ["plain text line"],
          legacy)
    oneshot = eventually(lambda: loki_lines('{service_name="e2e-oneshot"}'))
    check("a container that exited at once is still read", len(oneshot) == 1 and "start failed" in oneshot[0][2],
          oneshot)
    for svc in ("loki", "tempo", "prometheus", "alertmanager", "grafana", "caddy"):
        check(f"the stack's own {svc} logs arrive", bool(loki_lines('{service_name="%s"}' % svc, 10)))
    names = {s["stream"].get("service_name", "") for s in loki('{host="local"}', 30)}
    check("no stream lacks a service_name", "" not in names, sorted(names))

    print("== Traces")
    data = eventually(lambda: trace(TRACE_MAIN))
    check("the propagated trace is in Tempo with its query spans",
          {"POST /example/notes", "INSERT example_notes"} <= span_names(data), span_names(data))
    check("the agent set host.name on the trace", resource_attr(data, "host.name") == "local",
          resource_attr(data, "host.name"))
    check("span metrics reach Prometheus", eventually(lambda: prom('traces_spanmetrics_calls_total{service="e2e-api"}')))
    check("the service graph reaches Prometheus", eventually(lambda: prom("traces_service_graph_request_total")))

    print("== Metrics")
    for svc in ("e2e-api", "e2e-files"):
        found = eventually(lambda: prom(
            'http_server_request_duration_seconds_count{service_name="%s", host="local", env="development"}' % svc))
        check(f"{svc}: request metrics arrive with service_name, host and env", bool(found))
    ups = prom('up{service_name="e2e-api"}')
    check("one target per container, not one per exposed port", len(ups) == 1, len(ups))
    check("database pool series", bool(prom('go_sql_open_connections{service_name="e2e-api", db_name="postgres/example"}')))
    check("redis pool series", bool(prom('go_redis_pool_hit_total{service_name="e2e-api", db_name="redis/example"}')))
    now = int(time.time())
    _, ex = get_json("/api/datasources/proxy/uid/prometheus/api/v1/query_exemplars",
                     query='http_server_request_duration_seconds_bucket{service_name="e2e-api"}',
                     start=now - 1800, end=now)
    check("an exemplar links the latency to the propagated trace", TRACE_MAIN in json.dumps(ex))
    check("host metrics", bool(prom('node_filesystem_size_bytes{host="local"}')))
    check("a target file added while the agent runs is scraped within a minute",
          eventually(lambda: prom('up{service_name="e2e-host-service", host="local"} == 1'), 60))
    check("the agent reports itself", bool(prom('up{job="alloy", host="local"} == 1')))
    # The series the span alerts read; the failure counters only exist once something fails (agent-limits.sh).
    check("the agent's span queue is measured", bool(prom(
        'otelcol_exporter_queue_capacity{job="alloy", host="local", data_type="traces"}')))
    check("the agent runs with the GOMEMLIMIT compose sets", bool(prom(
        'go_gc_gomemlimit_bytes{job="alloy", host="local"} == 200 * 1024 * 1024')))
    check("host is the agent's word, even where a series brings its own", bool(prom(
        'loki_write_dropped_entries_total{host="local", exported_host="caddy"}')) and not prom(
        'count by (host) ({job=~".+", host!="local"})'))
    check("no log lines or samples were lost in this run", not prom(
        '{__name__=~"loki_write_dropped_entries_total|prometheus_remote_storage_samples_failed_total", host="local"}'
        ' > 0'))
    check("no spans were lost or refused in this run", not prom(
        '{__name__=~"otelcol_exporter_(enqueue|send)_failed_spans_total|otelcol_processor_memory_limiter_refused'
        '_spans_total", job="alloy", host="local"} > 0'))
    for svc in ("loki", "tempo", "prometheus", "alertmanager", "grafana", "caddy"):
        check(f"the stack's own {svc} is scraped", bool(prom('up{service_name="%s"} == 1' % svc)))

    print("== Rules and alerts")
    _, rules = get_json("/api/datasources/proxy/uid/prometheus/api/v1/rules")
    groups = {g["name"] for g in rules.get("data", {}).get("groups", [])}
    check("every rule group is loaded", groups >= {"observability-stack", "services-recording", "services"},
          sorted(groups))
    check("recording rules produce data",
          eventually(lambda: prom('service_name:http_server_requests:rate5m{service_name="e2e-api"}'), 120))

    def watchdog():
        _, alerts = get_json("/api/datasources/proxy/uid/alertmanager/api/v2/alerts")
        return [a for a in alerts if a.get("labels", {}).get("alertname") == "Watchdog"] if isinstance(
            alerts, list) else []
    check("Watchdog reaches the Alertmanager, for the outside heartbeat", eventually(watchdog, 120))
    reloads = prom("prometheus_config_last_reload_success_timestamp_seconds")
    before = float(reloads[0]["value"][1]) if reloads else 0
    subprocess.run(["docker", "compose", "-p", SERVER_PROJECT, "--env-file", "local/server.env", "-f",
                    "server/compose.yaml", "kill", "-s", "HUP", "prometheus"], capture_output=True, check=True)
    check("SIGHUP rereads the rules, as reload-rules does", eventually(lambda: prom(
        "prometheus_config_last_reload_successful == 1 and prometheus_config_last_reload_success_timestamp_seconds > %f"
        % before), 60))


def phase_host(added):
    password = os.environ["E2E_HOST_PASSWORD"]
    print(f"== A host {'added with' if added else 'revoked from'} scripts/add-host.sh")
    for path in ("/loki/api/v1/push", "/api/v1/write", "/otlp/v1/traces"):
        code = request(path, auth=("e2e-host", password), method="POST", body=b"{}")[0]
        if added:
            check(f"{path} lets the new host through after a Caddy reload", code != 401, code)
        else:
            check(f"{path} refuses it once its file is gone", code == 401, code)


def phase_outage():
    print("== After the agent was down")
    for svc in ("e2e-api", "e2e-files"):
        lines = eventually(lambda: loki_lines('{service_name="%s"} | trace_id="%s"' % (svc, TRACE_OUTAGE)))
        check(f"{svc}: lines written while the agent was down arrive", len(lines) >= 1, len(lines))
    check("spans sent while the agent was down arrive, retried by the service",
          bool(eventually(lambda: trace(TRACE_OUTAGE))))


def phase_losses():
    print("== After the host's credentials were gone")
    for alert in ("AgentLosingLogs", "AgentLosingMetrics", "AgentLosingSpans"):
        check(f"{alert} fires for the host once it can report again", eventually(lambda: prom(
            'ALERTS{alertname="%s", alertstate="firing", host="local"}' % alert), 150))
        _, alerts = get_json("/api/datasources/proxy/uid/alertmanager/api/v2/alerts", filter=f'alertname="{alert}"')
        check(f"{alert} reaches the Alertmanager", alerts)
    check("new lines arrive again", eventually(lambda: loki('{service_name="caddy"}', 1)))


def phase_restart():
    print("== After restarting Loki, Tempo and Prometheus")
    check("logs survive", bool(eventually(lambda: loki_lines('{service_name="e2e-api"} | trace_id="%s"' % TRACE_MAIN))))
    check("traces survive", bool(eventually(lambda: trace(TRACE_MAIN))))
    check("metrics survive", bool(eventually(lambda: prom(
        'max_over_time(http_server_request_duration_seconds_count{service_name="e2e-api"}[30m])'))))


{"main": phase_main, "host-added": lambda: phase_host(True), "host-revoked": lambda: phase_host(False),
 "outage": phase_outage, "restart": phase_restart, "losses": phase_losses}[sys.argv[1]]()
print(f"   {sum(results)}/{len(results)} passed")
sys.exit(0 if all(results) else 1)
