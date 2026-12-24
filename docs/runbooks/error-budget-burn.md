# Error budget burn

**Alerts:** `QuoteErrorBudgetFastBurn` (page), `QuoteErrorBudgetSlowBurn` (ticket)

**Meaning:** quotes are failing fast enough to use up the 99% SLO. Kubernetes will not
fix this alone, because a replica that returns errors can still pass its health checks.

1. Is it one replica or all of them?
   ```promql
   sum by (pod) (rate(http_requests_total{route="/quote",status="500"}[2m]))
   ```
2. **One replica:** save its logs, then replace it.
   ```bash
   kubectl -n quote logs POD > pod.log
   kubectl -n quote delete pod POD
   ```
3. **All replicas:** suspect the last release. Revert the image bump in Git and push;
   Argo CD rolls it back. Do not use `kubectl rollout undo`: Argo CD would reverse it.
   ```bash
   git log --oneline -- deploy/envs/gitops.yaml
   git revert COMMIT && git push
   ```
4. Confirm that `quote:error_ratio:rate5m` is falling. The alert clears within about 5 minutes.
