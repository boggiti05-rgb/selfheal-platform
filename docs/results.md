# Recovery results

`make chaos` adds a row per experiment. Lost requests are counted by the client
(10 requests per second), so they include timeouts the server never saw.

| Time (UTC) | Fault | Recovery | Lost requests | What fixed it |
|---|---|---|---|---|
