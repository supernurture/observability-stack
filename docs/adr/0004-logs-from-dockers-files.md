# 0004: Container logs from Docker's json-file logs, named by a container label

**Decision:** the agent tails `/var/lib/docker/containers/*/*-json.log`. The service name is the
container's `observability.service_name` label, which the `labels-regex` log option copies into every
line.

**Why:** tailing the files reads a container that exited before discovery saw it, the crash that
matters most, and lines written while the agent was down. Discovery through the Docker API sees only
running containers, every few seconds. The label makes onboarding a compose change, with nothing to
configure on the agent.

**Cost:** a container without the `labels-regex` option is not collected; the contract says so.
