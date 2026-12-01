# 0002: One process per component, on the local filesystem

**Decision:** Loki and Tempo run monolithic (`target: all`) and Prometheus as itself, each storing to
a local filesystem ([0007](0007-a-filesystem-per-store.md)).

**Why:** one server, no object store to run, nothing to coordinate. It gives up durability and
scale, which one server does not have either way; backups cover the first.

**Revisit when:** the disk cannot hold the retention, or the stack needs a second server. The next step
is S3-compatible storage (MinIO, or a cloud bucket) for Loki and Tempo, and Mimir in place of Prometheus
([0005](0005-prometheus-not-mimir.md)); the agents and the contract do not change.
