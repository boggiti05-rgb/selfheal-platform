#!/usr/bin/env bash
# Break one replica, time the recovery, and count the requests clients lost.
# Usage: chaos.sh crash|hang|unready|errors|drift|all
set -euo pipefail
cd "$(dirname "$0")/.."

NS=quote
LIMIT=${LIMIT:-120} # seconds before a recovery counts as failed
RESULTS=${RESULTS:-docs/results.md}
k() { kubectl --context kind-selfheal -n "$NS" "$@"; }

pick_pod() { # skips pods that are already shutting down after a rollout
  local pods
  pods=$(k get pods -l app.kubernetes.io/component=api --field-selector=status.phase=Running \
    -o go-template='{{range .items}}{{if not .metadata.deletionTimestamp}}{{.metadata.name}} {{end}}{{end}}')
  [[ -n $pods ]] || { echo "No running quote-api pods. Run: make up" >&2; return 1; }
  echo "${pods%% *}"
}
restarts() { k get pod "$1" -o jsonpath='{.status.containerStatuses[0].restartCount}'; }
is_ready() { [[ $(k get pod "$1" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}') == True ]]; }
not_ready() { ! is_ready "$1"; }
restarted() { (($(restarts "$1") > $2)) && is_ready "$1"; }
client_failures() { k logs deployment/load-generator --tail=1 | sed -E 's/.*"failed": ([0-9]+).*/\1/'; }

has_traffic() { [[ $(client_failures) =~ ^[0-9]+$ ]]; }

inject() { # pod, path
  k exec "$1" -- python -c \
    "import urllib.request as u; u.urlopen(u.Request('http://localhost:8000/chaos/$2', method='POST'), timeout=5)"
}

wait_until() { # command...
  local deadline=$((SECONDS + LIMIT))
  until "$@"; do
    ((SECONDS < deadline)) || { echo "Gave up after ${LIMIT}s: $*" >&2; return 1; }
    sleep 0.5
  done
}

record() { # fault, seconds, lost, healed by
  local now row
  now=$(date -u +'%F %H:%M')
  row="| $now | $1 | ${2}s | $3 | $4 |"
  echo "$row"
  echo "$row" >>"$RESULTS"
}

run_restart_fault() { # fault
  local pod count lost start took
  pod=$(pick_pod)
  count=$(restarts "$pod")
  lost=$(client_failures)
  start=$SECONDS
  echo "Injecting $1 into $pod"
  inject "$pod" "$1"
  wait_until restarted "$pod" "$count"
  took=$((SECONDS - start))
  sleep 3 # let the load generator log its latest count
  record "$1" "$took" $(($(client_failures) - lost)) "kubelet restarted the container"
}

run_unready() {
  local pod lost start took
  pod=$(pick_pod)
  lost=$(client_failures)
  start=$SECONDS
  echo "Making $pod unready for 20s"
  inject "$pod" "unready?seconds=20"
  wait_until not_ready "$pod"
  wait_until is_ready "$pod"
  took=$((SECONDS - start))
  sleep 3
  record unready "$took" $(($(client_failures) - lost)) "traffic moved to other replicas"
}

run_errors() {
  # Probes stay green here, so nothing heals it. We watch for 30s, then act
  # like the on-call engineer following the runbook.
  local pod lost start took
  pod=$(pick_pod)
  lost=$(client_failures)
  start=$SECONDS
  echo "$pod now fails every quote. Kubernetes will not notice; waiting 30s"
  inject "$pod" "errors?rate=1"
  sleep 30
  is_ready "$pod" || { echo "Expected $pod to still look healthy" >&2; return 1; }
  k delete pod "$pod" --wait=true
  k rollout status deployment/quote-api --timeout "${LIMIT}s"
  took=$((SECONDS - start))
  sleep 3
  record errors "$took" $(($(client_failures) - lost)) "nothing: a person deleted the pod"
}

run_drift() {
  kubectl --context kind-selfheal -n argocd get application quote-api >/dev/null || {
    echo "Drift needs Argo CD. Run: make gitops" >&2
    return 1
  }
  local lost start took
  lost=$(client_failures)
  start=$SECONDS
  echo "Deleting the Service by hand"
  k delete service quote-api
  wait_until k get service quote-api -o name
  took=$((SECONDS - start))
  sleep 3
  record drift "$took" $(($(client_failures) - lost)) "Argo CD restored it from Git"
}

[[ ${1:-all} =~ ^(crash|hang|unready|errors|drift|all)$ ]] || {
  echo "Usage: $0 crash|hang|unready|errors|drift|all" >&2
  exit 2
}
wait_until has_traffic

case "${1:-all}" in
  crash | hang) run_restart_fault "$1" ;;
  unready) run_unready ;;
  errors) run_errors ;;
  drift) run_drift ;;
  all)
    run_restart_fault crash
    run_restart_fault hang
    run_unready
    run_errors
    ;;
esac
