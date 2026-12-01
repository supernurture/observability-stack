# Watchdog

**Means:** nothing is wrong. It always fires, so that its absence means something is: the stack, its
server, or the path from Prometheus to Alertmanager.

**How it is watched:** Alertmanager sends it every minute to the `heartbeat` receiver, an outside dead
man's switch that pages when the pings stop ([operations](../operations.md#sending-alerts-somewhere)).
Until that receiver has an integration, nothing watches the stack itself.

**When the heartbeat pages:** check the server is up, then `docker compose ps` in `server/`: Prometheus
and Alertmanager must both be running. Silence nothing here; silencing Watchdog silences the alarm.
