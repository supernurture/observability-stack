SHELL := bash

# The images the stack runs, read from compose: Dependabot bumps those files only, so a pin copied
# here would go stale and validate against an old version.
image = $(shell scripts/image.sh $(1) $(2))
ALLOY_IMAGE        := $(call image,grafana/alloy,agent/compose.yaml)
LOKI_IMAGE         := $(call image,grafana/loki,server/compose.yaml)
TEMPO_IMAGE        := $(call image,grafana/tempo,server/compose.yaml)
CADDY_IMAGE        := $(call image,caddy,server/compose.yaml)
PROMETHEUS_IMAGE   := $(call image,prom/prometheus,server/compose.yaml)
ALERTMANAGER_IMAGE := $(call image,prom/alertmanager,server/compose.yaml)

ALLOY_FILES := $(wildcard agent/alloy/*.alloy)
PROMTOOL    := docker run --rm --entrypoint promtool -v "$(CURDIR)/server:/s:ro" -w /s/rules-tests $(PROMETHEUS_IMAGE)

AGENT  = docker compose -p $(AGENT_PROJECT) --env-file local/agent.env -f agent/compose.yaml
SERVER = docker compose -p $(SERVER_PROJECT) --env-file local/server.env -f server/compose.yaml
AGENT_PROJECT  ?= observability-agent
SERVER_PROJECT ?= observability-stack

.PHONY: help validate fmt local-up local-down local-clean reload-rules test-scripts e2e

help: ## List targets
	@grep -E '^[a-z0-9-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN{FS=":.*## "}{printf "  %-13s %s\n", $$1, $$2}'

validate: ## Check every config the way its component reads it
	$(AGENT) config -q
	$(SERVER) config -q
	for f in $(notdir $(ALLOY_FILES)); do docker run --rm -v "$(CURDIR)/agent/alloy:/c:ro" $(ALLOY_IMAGE) fmt --test /c/$$f || exit 1; done
	docker run --rm --env-file local/agent.env -v "$(CURDIR)/agent/alloy:/etc/alloy:ro" $(ALLOY_IMAGE) validate /etc/alloy
	docker run --rm -v "$(CURDIR)/server/loki/config.yaml:/c.yaml:ro" $(LOKI_IMAGE) -config.file=/c.yaml -config.expand-env=true -verify-config
	docker run --rm -v "$(CURDIR)/server/tempo/config.yaml:/c.yaml:ro" $(TEMPO_IMAGE) -config.file=/c.yaml -config.expand-env=true -config.verify=true -config.verify-errors-only=true
	docker run --rm --env-file local/server.env -v "$(CURDIR)/server/proxy/Caddyfile:/etc/caddy/Caddyfile:ro" -v "$(CURDIR)/local/ingest-users:/etc/caddy/users:ro" $(CADDY_IMAGE) caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
	docker run --rm --entrypoint promtool -v "$(CURDIR)/server/prometheus/prometheus.yml:/etc/prometheus/prometheus.yml:ro" -v "$(CURDIR)/server/rules:/etc/prometheus/rules:ro" $(PROMETHEUS_IMAGE) check config /etc/prometheus/prometheus.yml
	$(PROMTOOL) test rules $(notdir $(wildcard server/rules-tests/*.test.yaml))
	docker run --rm --entrypoint amtool -v "$(CURDIR)/server/alertmanager/alertmanager.yml:/c.yml:ro" $(ALERTMANAGER_IMAGE) check-config /c.yml
	python3 -I scripts/check-dashboards.py server/grafana/dashboards

fmt: ## Format the Alloy config in place
	for f in $(notdir $(ALLOY_FILES)); do docker run --rm -u "$$(id -u):$$(id -g)" -v "$(CURDIR)/agent/alloy:/c" $(ALLOY_IMAGE) fmt -w /c/$$f || exit 1; done

local-up: ## Run the agent and the stack on this machine (https://localhost:8443, admin / local-admin-password)
	mkdir -p agent/local-logs && chmod 0777 agent/local-logs
	$(AGENT) up -d --wait
	$(SERVER) up -d --wait

local-down: ## Stop both, keeping their data
	$(SERVER) down
	$(AGENT) down

local-clean: ## Stop both and delete their data
	$(SERVER) down -v
	$(AGENT) down -v

reload-rules: ## Make the local Prometheus reread server/rules/ (on a server: docker compose kill -s HUP prometheus)
	$(SERVER) kill -s HUP prometheus

test-scripts: ## Run scripts/data-volume.sh as root in a privileged container: create, grow, remount
	tests/scripts/data-volume.test.sh

e2e: ## The scripts, a full volume, then the stack and a reference service; check every signal arrives
	tests/e2e/run.sh
