# 0001: An agent on every host, pushing to one stack

**Decision:** each host runs one Alloy agent that collects next to its services and pushes to the
central stack through one authenticated HTTPS endpoint.

**Why:** the stack never reaches into a host, so hosts can sit behind NAT or on other networks; one
endpoint is one place for TLS and credentials. Collecting next to the service lets logs be read from
files (surviving an agent's downtime, and about an hour of the stack's) and metrics be scraped (with `up` as a liveness signal),
while traces are pushed over OTLP, the one way they travel.

**Instead of:** services pushing straight to the stack, which loses logs during an outage and needs the
stack's credentials in every service.
