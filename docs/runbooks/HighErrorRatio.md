# HighErrorRatio

**Means:** over 5% of `service_name`'s requests in `env` have answered 5xx for 10 minutes, at more than
0.1 requests a second.

**Check:**
1. **Service overview** → the service: *Errors by route* shows where.
2. The **Logs** panel at level `ERROR`; each line links to its trace.
3. *Error traces* shows which span failed: the service, or a dependency.

**Recover:** roll back the last deploy if it lines up; otherwise fix the failing dependency.
