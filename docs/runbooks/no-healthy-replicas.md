# No healthy replicas

**Alert:** `QuoteNoHealthyReplicas`: Prometheus cannot scrape any replica.

This is either a full outage or broken monitoring. Find out which first:

```bash
kubectl -n quote get pods
kubectl -n quote logs deployment/load-generator --tail=3
```

- **Clients succeed:** monitoring is broken. Check the ServiceMonitor and NetworkPolicy.
- **`ImagePullBackOff`:** bad tag, or the GHCR package is private.
- **`CrashLoopBackOff`:** `kubectl -n quote logs POD --previous`, then revert the last release.
- **`Pending`:** no room in the cluster. `kubectl -n quote describe pod POD`.
