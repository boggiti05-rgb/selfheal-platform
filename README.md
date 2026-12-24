# selfheal-platform

[![ci](https://github.com/boggiti05-rgb/selfheal-platform/actions/workflows/ci.yaml/badge.svg)](https://github.com/boggiti05-rgb/selfheal-platform/actions/workflows/ci.yaml)

Everyone says Kubernetes is self-healing. This project breaks a service on purpose to find out
which failures it really heals, how long that takes, and which ones still need a person.

It runs on a laptop with one command and costs nothing.

## What heals, and what does not

| Fault | What happens | Healed by |
|---|---|---|
| **crash** | The process exits | kubelet restarts the container |
| **hang** | The process stops answering and ignores SIGTERM | Readiness removes it from traffic, then liveness kills it |
| **unready** | The replica asks for a break | Traffic moves away, and returns when it is ready |
| **drift** | Someone deletes the Service by hand | Argo CD restores it from Git |
| **errors** | One replica fails every request | **Nothing.** Its health checks still pass |

The last row is why the platform has alerts. A replica can return nothing but errors and look
perfectly healthy to Kubernetes, so an error-budget alert pages a person with a runbook.

CI builds a fresh cluster and runs the first three faults plus `errors` on every push. The run
fails if the service does not recover. Measured times are in each run's summary, and `make chaos`
adds yours to [docs/results.md](docs/results.md).

## Architecture

```mermaid
flowchart LR
  dev([git push]) --> ci[GitHub Actions<br/>test, chaos, scan]
  ci -->|image + SBOM| ghcr[(GHCR)]
  ci -->|commits new tag| git[(Git: deploy/)]
  git --> argo[Argo CD]
  subgraph kind cluster
    argo -->|sync + undo drift| api[quote-api<br/>3 to 8 replicas]
    load[load generator] --> api
    ghcr -.-> api
    prom[Prometheus] -->|scrape| api
    prom --> graf[Grafana]
    prom --> alert[Burn-rate alerts]
  end
  alert --> runbook([Person + runbook])
```

## Run it

You need Docker (about 6 GB of memory), [kind](https://kind.sigs.k8s.io), kubectl, Helm and
make. On Windows, use WSL 2.

```bash
make up                  # cluster, monitoring and app
make chaos FAULT=hang    # or crash, unready, errors, all
make grafana             # open the "quote-api: self-healing" dashboard and watch
make down                # delete everything
```

To add GitOps, push this repo to GitHub, wait for CI to go green, and make the `quote-api`
package public in its GitHub settings. Then:

```bash
git pull       # CI committed the image tag
make gitops    # Argo CD takes over the app
make drift     # delete the Service and time its return
```

## Design decisions

- **Readiness is stricter than liveness.** A slow replica loses traffic after about 4 seconds but
  is only restarted after about 15. Equal settings would restart pods for brief slowness.
- **The hang is real.** It blocks the event loop instead of flipping a "fail the probe" flag. That
  shows a hung process ignores SIGTERM, so the liveness probe has its own 5-second grace period.
- **Alerts use burn rate, not a fixed error count.** Each needs a long and a short window to agree,
  so a short burst does not page and a recovery clears quickly. The rules have
  [unit tests](tests/prometheus/rules_test.yaml), including cases that must stay quiet.
- **No replica count in Git.** The autoscaler owns it. Otherwise Argo CD would undo every scale-up.
- **Lost requests are counted by the client.** The server cannot count a request it never answered.
- **CI never touches the cluster.** It commits an image tag and Argo CD pulls it, so no cluster
  credentials live in GitHub, and a rollback is a `git revert`.
- **Security defaults:** non-root, read-only filesystem, no outbound network, actions pinned to
  commit hashes, and fault injection off unless an environment turns it on.

## Limits

- Alerts show in Prometheus but are not sent anywhere. Real use needs an Alertmanager receiver.
- It is one cluster on one machine, so it says nothing about losing a node group or a region.
- `quote-api` is stateless on purpose. Healing a database is a different and harder problem.
- A bad release that passes its probes still reaches every replica. A canary step, such as Argo
  Rollouts watching the same error ratio, would close that gap.

## Layout

```
app/              the service and the load generator
deploy/chart/     Helm chart, alert rules, Grafana dashboard, chart tests
deploy/envs/      settings for local, GitOps and monitoring
scripts/          up, gitops, chaos
docs/runbooks/    one per alert
```
