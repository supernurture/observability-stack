# 0006: Agents get only what they need

**Decision:** each host pushes with its own credentials, and reads the Docker API only through a proxy
that allows `GET` under `/containers` and `/networks`.

**Why:** with one shared password, any host that leaks it can push as every other, and revoking it
means rotating all of them. A per-host user (`scripts/add-host.sh`) is revoked by deleting one file.
A `:ro` mount of `docker.sock` restricts the file, not the API behind it: the agent could start a
privileged container and own the host. The proxy refuses every write and every other endpoint. It does
not hide data: `GET /containers/<id>/...` reads any container's environment, logs and files. The agent
could read those anyway, since it mounts the host's root for disk metrics, so treat a compromised agent as
having read the whole host.

**Cost:** one more step per new host, and one more small container on each.
