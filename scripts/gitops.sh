#!/usr/bin/env bash
# Install Argo CD and point it at this repository's main branch.
set -euo pipefail
cd "$(dirname "$0")/.."

ARGOCD_VERSION=v3.6.7

if grep -q set-by-ci deploy/envs/gitops.yaml; then
  echo "CI has not published an image yet. Push to main, wait for CI, then: git pull" >&2
  exit 1
fi

repo_url=$(git remote get-url origin | sed -E 's#^git@github\.com:#https://github.com/#')
kubectl config use-context kind-selfheal

kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
# Server-side apply: Argo CD's CRDs are too big for the client-side annotation.
kubectl apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"
kubectl -n argocd rollout status deployment/argocd-repo-server --timeout 5m
kubectl -n argocd rollout status statefulset/argocd-application-controller --timeout 5m

# One owner at a time: remove the copy that `make up` installed.
if helm status quote-api --namespace quote >/dev/null 2>&1; then
  helm uninstall quote-api --namespace quote --wait
fi

sed "s#REPO_URL#${repo_url}#" deploy/argocd/application.yaml | kubectl apply -f -
kubectl -n argocd wait application/quote-api --for=jsonpath='{.status.sync.status}'=Synced --timeout 5m
kubectl -n argocd wait application/quote-api --for=jsonpath='{.status.health.status}'=Healthy --timeout 5m
echo "Argo CD now owns the app. Try: make drift"
