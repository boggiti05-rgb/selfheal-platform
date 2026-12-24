# High latency

**Alert:** `QuoteLatencyHigh`: p95 above 500 ms for 2 minutes.

1. Is it load? Check whether the autoscaler is at its limit.
   ```bash
   kubectl -n quote get hpa quote-api
   ```
   At `maxReplicas`: raise `autoscaling.maxReplicas` in Git.
2. Is it one replica?
   ```promql
   histogram_quantile(0.95, sum by (le, pod) (rate(http_request_duration_seconds_bucket{route="/quote"}[2m])))
   ```
   One slow pod: save its logs and delete it.
3. Neither: compare the start time with the last deploy, and revert it if they match.
