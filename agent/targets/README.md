# Host services to scrape

Services running on the host itself, not in a container, are listed here, one JSON file per service.
The agent rereads them every 30 seconds; no restart is needed.

```json
[{"targets": ["host.docker.internal:9464"], "labels": {"service_name": "billing-api"}}]
```

`host.docker.internal` resolves to the host inside the agent container (see `extra_hosts` in
`compose.yaml`), so the service must listen on more than `127.0.0.1`; keep the port closed to the outside
with the host's firewall. Containers need no file here: they are found by their labels.
