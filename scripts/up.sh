#!/usr/bin/env bash
# Build everything from this folder. Safe to run again.
set -euo pipefail
cd "$(dirname "$0")/.."

MONITORING_CHART=96.9.5
METRICS_SERVER_CHART=3.14.0

for tool in docker kind kubectl helm; do
  command -v "$tool" >/dev/null || { echo "Missing: $tool" >&2; exit 1; }
done

[[ $'\n'$(kind get clusters 2>/dev/null)$'\n' == *$'\nselfheal\n'* ]] || kind create cluster --config deploy/kind/cluster.yaml
kubectl config use-context kind-selfheal

docker build -t quote-api:local .
kind load docker-image quote-api:local --name selfheal

# kind's kubelets use self-signed certificates, hence the insecure flag.
helm upgrade --install metrics-server metrics-server --version "$METRICS_SERVER_CHART" \
  --repo https://kubernetes-sigs.github.io/metrics-server/ \
  --namespace kube-system --set 'args={--kubelet-insecure-tls}'

helm upgrade --install monitoring kube-prometheus-stack --version "$MONITORING_CHART" \
  --repo https://prometheus-community.github.io/helm-charts \
  --namespace monitoring --create-namespace --values deploy/envs/monitoring.yaml --wait --timeout 10m

helm upgrade --install quote-api deploy/chart \
  --namespace quote --create-namespace --values deploy/envs/local.yaml --wait --timeout 5m

# The image tag never changes locally, so restart to pick up a rebuild.
kubectl -n quote rollout restart deployment/quote-api deployment/load-generator
kubectl -n quote rollout status deployment/quote-api --timeout 3m
kubectl -n quote rollout status deployment/load-generator --timeout 3m
echo "Ready. Try: make chaos FAULT=hang"
