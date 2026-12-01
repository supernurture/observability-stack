# AgentNotReporting

**Means:** a host's agent reported in the last 6 hours and has not for 5 minutes. Its logs, metrics and
traces are not arriving; services on it still run.

**Check:**
1. On the host: `docker compose -f /opt/observability-stack/agent/compose.yaml ps` and `logs alloy`.
2. Refused pushes (`401`) mean the host's file in `server/proxy/users/` is missing or its password
   differs from `INGEST_PASSWORD`; TLS errors mean the certificate or its name.
3. From the host: `curl -I $CENTRAL_URL`. No answer means the network or the stack's proxy.

**Recover:** `docker compose up -d` on the host. A stopped agent resumes from its saved positions, so lines
written meanwhile arrive late, not lost, while Docker still holds them (`max-size` × `max-file`); its
metrics and traces have a gap. A **running** agent answered `401` is dropping all three: stop it until the
credentials are fixed.
A host retired on purpose clears the alert by itself after 6 hours.
