# The service contract

What a service emits so the stack collects it without per-service configuration. It holds for any
language; [go-template](https://github.com/supernurture/go-template) follows it out of the box.

## Identity

Every signal names its service the same way, so a trace, its log lines and its metrics join up:

| Signal | Where the name comes from |
| --- | --- |
| Traces | the OTLP resource attribute `service.name` |
| Logs | the container label `observability.service_name`; for a host log file, the line's `application_name`, else its directory |
| Metrics | the container label `observability.service_name`, or `service_name` in a [host target file](../agent/targets/README.md) |

The agent adds the `host` and `env` labels to every signal; a service does not set those labels itself.
On metrics the agent's win, and a service's own become `exported_host` and `exported_env`.
On traces, a service's own `deployment.environment.name` is kept, and filled in only when absent.

## Containers

Join the agent's network and label the container. Copy this into the service's compose file:

```yaml
services:
  api:
    labels:
      observability.service_name: billing-api # required: the name on every signal
      observability.metrics_port: "9464"      # optional: scrape /metrics on this port
      # observability.metrics_path: /metrics  # optional: another path
    logging:
      driver: json-file
      options:
        max-size: 10m
        max-file: "3"
        labels-regex: "^observability\\." # copies the labels into each line, for the agent
    networks: [default, observability]

networks:
  observability:
    name: observability
    external: true
```

Without `labels-regex` the container's logs are dropped: the agent reads Docker's log files, and that
option is what puts the service name in them.

## Traces

OTLP over HTTP (`:4318`) or gRPC (`:4317`) to the agent: `http://agent:4318` from a container on the
`observability` network, `http://localhost:4318` from a service on the host. Set `service.name`;
`deployment.environment.name` and `host.name` are filled in by the agent when absent.

## Logs

One JSON object per line, to stdout or stderr in a container, to a file under the agent's `HOST_LOG_DIR`
on a host. Lines that are not JSON are kept, without a `level` or their own time.

| Field | Required | Meaning |
| --- | --- | --- |
| `message` | yes | the line's text |
| `level` | yes | `DEBUG`, `INFO`, `WARN` or `ERROR`; becomes the `level` label |
| `timestamp` | yes | the line's time: Go layout `2006-01-02T15:04:05.000Z0700` or RFC 3339 |
| `application_name` | host files | the service name, for a file outside a container |
| `trace_id`, `span_id` | inside a traced request | lowercase hex, as the OpenTelemetry spec names them for non-OTLP logs; links the line to its trace |
| `request_id` | recommended | one per request, shared by every line it writes |

`trace_id`, `span_id` and `request_id` become structured metadata, searchable but never labels: one per
request would each start a stream. Any other field stays in the line, for `| json` at query time.

## Metrics

Prometheus or OpenMetrics on a port of the service's own, apart from its API, reachable by the agent
only. Use the OpenTelemetry HTTP names, so one dashboard fits every service:

| Series | Labels |
| --- | --- |
| `http_server_request_duration_seconds` (histogram) | `http_request_method`, `http_route` (the template, never the raw path), `http_response_status_code` |
| `http_server_active_requests` (gauge) | `http_request_method` |
| `go_sql_*`, `go_redis_pool_*` (Go), or the language's equivalent | `db_name` |

Keep every label bounded. A request's `trace_id` belongs in an exemplar, not a label. The agent asks
for OpenMetrics first, which is the only format that carries exemplars.

A scrape over 20,000 samples, 40 labels on a series, or a 512-character label value fails whole, and
fires `TargetDown`: a service with an unbounded label is stopped at the agent, not stored.

## What the stack does with it

The [Service overview](../server/grafana/dashboards/service-overview.json) dashboard and the
[service alerts](../server/rules/services.yaml) (error ratio, latency, pool saturation) work
for any service that follows this, with nothing to configure.
