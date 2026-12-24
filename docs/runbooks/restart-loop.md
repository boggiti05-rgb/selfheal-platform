# Restart loop

**Alert:** `QuoteRestartLoop`: more than 3 restarts in 15 minutes.

Restarts are self-healing doing its job, but a steady stream of them means it is covering
up a real fault.

```bash
kubectl -n quote get pods
kubectl -n quote describe pod POD | grep -A6 'Last State'
kubectl -n quote logs POD --previous
```

- **`OOMKilled`:** memory leak or limit too low. Check the trend before raising the limit.
- **Exit code 137 without OOM:** killed after failing liveness, so the process hung.
- **Exit code 1:** the app crashed. The previous logs have the traceback.
