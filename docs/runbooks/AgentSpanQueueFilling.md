# AgentSpanQueueFilling

**Means:** spans reach the agent on `host` faster than they leave. At 100% it drops them **silently**: the
service still gets 200 and does not retry ([AgentLosingSpans](AgentLosingSpans.md)).

**Check:** `docker compose logs alloy` for "Exporting failed"; then Tempo and Caddy on the stack. With the
whole stack down this alert cannot arrive; the Watchdog heartbeat covers that.

**Recover:** bring Tempo back, or lower the busy service's sampling. The queue lives in memory: restarting
the agent loses what is in it.
