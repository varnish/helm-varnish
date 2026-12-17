#!/usr/bin/env bash
#
# Checks that a running release made with the last published chart and default
# values can be upgraded to the chart of this repository: helm upgrade alone,
# nothing deleted by hand, varnishd answers on its admin interface with the
# secret generated in the Pod, "helm test" passes, and the default liveness
# probe does not restart the container, with and without server.workDir.
#
# This uses the current kubectl context, and works in its own namespace. Pods
# do start here: the cluster must be able to pull the Varnish Cache image, and
# needs two schedulable nodes: the Pod of the published chart requires a node
# of its own, whatever the affinity of the Pod that replaces it, and the new Pod
# starts before the old one stops.
#
# The published chart is pulled from the registry, so this needs network
# access.
#
# Requires helm, jq and kubectl.
#
# Usage: upgrade-from-1.11.0.sh
set -euo pipefail

CHART_DIR=$(
  cd "$(dirname "$0")/../.." || exit 1
  pwd -P
)

RELEASE=e2e-up
NAMESPACE=e2e-cache-upgrade-from-1-11-0
DEPLOYMENT="$RELEASE-varnish-cache"
FROM_VERSION=1.11.0
SECRET_INIT=varnish-cache-secret
SECRET_FILE=/etc/varnish/shared/secret

fail() {
  echo "FAIL: $1: expected $2, got $3"
  exit 1
}

# A node that just joined keeps a not-ready taint until its network is up.
kubectl wait --for=condition=Ready nodes --all --timeout=180s >/dev/null
actual=$(kubectl get nodes -o json |
  jq '[.items[]
    | select(.spec.unschedulable != true)
    | select([.spec.taints[]? | select(.effect == "NoSchedule" or .effect == "NoExecute")] | length == 0)]
    | length')
[ "$actual" -ge 2 ] || fail "cluster size" "at least 2 schedulable nodes" "$actual"

cleanup() {
  helm uninstall "$RELEASE" --namespace "$NAMESPACE" >/dev/null 2>&1 || true
  kubectl delete namespace "$NAMESPACE" --ignore-not-found >/dev/null 2>&1 || true
}

# The namespace is deleted on exit, so only work in one created here: this
# fails if it already exists, or if the cluster cannot be reached.
kubectl create namespace "$NAMESPACE" >/dev/null
trap cleanup EXIT

get() {
  kubectl get --namespace "$NAMESPACE" "$@"
}

# Prints what is needed to understand why Pods did not get ready.
debug() {
  get pods -o wide || true
  kubectl describe pods --namespace "$NAMESPACE" || true
}

# liveness_command POD: prints the command of the liveness probe of the Varnish
# container as a JSON array.
liveness_command() {
  get pod "$1" -o json |
    jq -c '.spec.containers[] | select(.name == "varnish-cache") | .livenessProbe.exec.command'
}

# liveness_run POD: runs the command of the liveness probe as it is declared,
# and prints its output.
liveness_run() {
  local command
  mapfile -t command < <(liveness_command "$1" | jq -r '.[]')
  kubectl exec "$1" --namespace "$NAMESPACE" -c varnish-cache -- "${command[@]}" 2>&1 || true
}

# Prints the name of the Pods made by the chart of this repository, leaving
# out those of the previous chart that are still terminating.
new_pods() {
  get pods -l "app.kubernetes.io/instance=$RELEASE" -o json |
    jq -r --arg init "$SECRET_INIT" '.items[]
      | select(.metadata.deletionTimestamp == null)
      | select([.spec.initContainers[]?.name] | index($init))
      | .metadata.name'
}

if ! actual=$(helm install "$RELEASE" oci://registry-1.docker.io/varnish/varnish-cache \
  --version "$FROM_VERSION" --namespace "$NAMESPACE" --wait --timeout 5m 2>&1); then
  debug
  fail "install the $FROM_VERSION chart" "a ready release" "'$actual'"
fi
deployment_uid=$(get deployment "$DEPLOYMENT" -o jsonpath='{.metadata.uid}')
service_uid=$(get service "$DEPLOYMENT" -o jsonpath='{.metadata.uid}')
[ -n "$deployment_uid" ] || fail "install creates the Deployment" "a uid" "nothing"
[ -n "$service_uid" ] || fail "install creates the Service" "a uid" "nothing"

# The chart of this repository has symbolic links, helm warns about each of
# them.
if ! actual=$(helm upgrade "$RELEASE" "$CHART_DIR" --namespace "$NAMESPACE" \
  --wait --timeout 5m 2>&1 | { grep -v 'symbolic link' || true; }); then
  debug
  fail "upgrade from $FROM_VERSION" "a ready release" "'$actual'"
fi
if ! actual=$(kubectl rollout status "deployment/$DEPLOYMENT" --namespace "$NAMESPACE" \
  --timeout=60s 2>&1); then
  debug
  fail "rollout after the upgrade" "a complete rollout" "'$actual'"
fi

actual=$(get deployment "$DEPLOYMENT" -o jsonpath='{.metadata.uid}')
[ "$actual" = "$deployment_uid" ] ||
  fail "Deployment is not recreated" "$deployment_uid" "'$actual'"
actual=$(get service "$DEPLOYMENT" -o jsonpath='{.metadata.uid}')
[ "$actual" = "$service_uid" ] || fail "Service is not recreated" "$service_uid" "'$actual'"
# The default Service type went from NodePort to ClusterIP: the Service is
# patched in place and Kubernetes releases its node ports.
actual=$(get service "$DEPLOYMENT" -o jsonpath='{.spec.type}')
[ "$actual" = ClusterIP ] || fail "Service type after the upgrade" "ClusterIP" "'$actual'"
actual=$(get service "$DEPLOYMENT" -o jsonpath='{.spec.ports[*].nodePort}')
[ -z "$actual" ] || fail "node ports are released" "nothing" "'$actual'"

pod=$(new_pods)
[ "$(echo "$pod" | grep -c . || true)" = 1 ] || fail "Pods after the upgrade" "1 new Pod" "'$pod'"

actual=$(kubectl exec "$pod" --namespace "$NAMESPACE" -c varnish-cache -- \
  varnishadm -T 127.0.0.1:6082 -S "$SECRET_FILE" ping 2>&1 || true)
[[ "$actual" == PONG* ]] || fail "varnishadm ping with the generated secret" "PONG" "'$actual'"
actual=$(kubectl exec "$pod" --namespace "$NAMESPACE" -c varnish-cache -- \
  stat -c %a "$SECRET_FILE" 2>&1 || true)
[ "$actual" = 644 ] || fail "mode of $SECRET_FILE" "644" "'$actual'"

# The test Pod requests / through the Service: the default VCL has no reachable
# backend, so Varnish answers 503, which is a pass.
if ! actual=$(helm test "$RELEASE" --namespace "$NAMESPACE" --timeout 2m 2>&1); then
  debug
  kubectl logs "$DEPLOYMENT-test-connection" --namespace "$NAMESPACE" || true
  fail "helm test" "a passing test" "'$actual'"
fi
# It is deleted once it passed, which can take until its grace period ends.
for _ in $(seq 60); do
  actual=$(get pod "$DEPLOYMENT-test-connection" --ignore-not-found -o name)
  [ -n "$actual" ] || break
  sleep 1
done
[ -z "$actual" ] || fail "test Pod is deleted once it passed" "nothing" "'$actual'"

echo "PASS: upgrade of a running release with default values from $FROM_VERSION"

# The default liveness probe asks the varnishd manager. server.workDir is empty
# by default in this chart: varnishd and varnishadm run without -n.
actual=$(liveness_command "$pod")
expected='["varnishadm","ping"]'
[ "$actual" = "$expected" ] || fail "default liveness probe" "$expected" "'$actual'"
actual=$(liveness_run "$pod")
[[ "$actual" == PONG* ]] || fail "liveness command in the Pod" "PONG" "'$actual'"

# A failing probe restarts the container about 100 seconds after its start: 30
# of initial delay, then 7 failures 10 seconds apart.
started=$(get pod "$pod" -o json |
  jq -r '.status.containerStatuses[] | select(.name == "varnish-cache") | .state.running.startedAt')
[ -n "$started" ] && [ "$started" != null ] ||
  fail "Varnish container state" "running" "'$(get pod "$pod" -o jsonpath='{.status.containerStatuses}')'"
remaining=$((115 - $(date +%s) + $(date -d "$started" +%s)))
[ "$remaining" -le 0 ] || sleep "$remaining"
status=$(get pod "$pod" -o json)
actual=$(echo "$status" |
  jq -r '.status.containerStatuses[] | select(.name == "varnish-cache") | .restartCount')
[ "$actual" = 0 ] || {
  debug
  fail "restarts 115 seconds after the start" "0" "'$actual'"
}
actual=$(echo "$status" | jq -r '.status.conditions[] | select(.type == "Ready") | .status')
[ "$actual" = True ] || {
  debug
  fail "Pod is ready 115 seconds after the start" "True" "'$actual'"
}
echo "PASS: the default liveness probe keeps the container running"

# The manager runs one CLI command at a time: the probe fails for as long as a
# slow one runs, while Varnish serves requests. A VCL whose vcl_init takes 40
# seconds makes 4 probes in a row fail, and the container must not be restarted.
before=$(date +%s)
if ! actual=$(kubectl exec "$pod" --namespace "$NAMESPACE" -c varnish-cache -- \
  varnishadm -t 100 vcl.inline slow \
  '"vcl 4.1; import vtc; backend default none; sub vcl_init { vtc.sleep(40s); }"' 2>&1); then
  debug
  fail "vcl.inline with a 40 seconds vcl_init" "a loaded VCL" "'$actual'"
fi
actual=$(($(date +%s) - before))
[ "$actual" -ge 40 ] || fail "duration of the slow vcl.inline" "40 seconds or more" "'$actual'"
actual=$(get pod "$pod" -o json |
  jq -r '.status.containerStatuses[] | select(.name == "varnish-cache") | .restartCount')
[ "$actual" = 0 ] || {
  debug
  fail "restarts after a CLI command of 40 seconds" "0" "'$actual'"
}
echo "PASS: a slow CLI command does not get the container restarted"

# With a working directory, which is the default of the Varnish Enterprise
# chart, the probe passes it to varnishadm through a shell.
if ! actual=$(helm upgrade "$RELEASE" "$CHART_DIR" --namespace "$NAMESPACE" \
  --set server.workDir=- --wait --timeout 5m 2>&1 | { grep -v 'symbolic link' || true; }); then
  debug
  fail "upgrade with server.workDir=-" "a ready release" "'$actual'"
fi
if ! actual=$(kubectl rollout status "deployment/$DEPLOYMENT" --namespace "$NAMESPACE" \
  --timeout=60s 2>&1); then
  debug
  fail "rollout with server.workDir=-" "a complete rollout" "'$actual'"
fi
pod=$(get pods -l "app.kubernetes.io/instance=$RELEASE" -o json |
  jq -r '.items[]
    | select(.metadata.deletionTimestamp == null)
    | select([.spec.containers[].env[]? | select(.name == "VARNISH_WORKDIR")] | length > 0)
    | .metadata.name')
[ "$(echo "$pod" | grep -c . || true)" = 1 ] ||
  fail "Pods with server.workDir=-" "1 new Pod" "'$pod'"
actual=$(liveness_command "$pod")
expected='["/bin/sh","-c","exec varnishadm -n \"$VARNISH_WORKDIR\" ping"]'
[ "$actual" = "$expected" ] ||
  fail "liveness probe with server.workDir=-" "$expected" "'$actual'"
actual=$(liveness_run "$pod")
[[ "$actual" == PONG* ]] ||
  fail "liveness command in the Pod with server.workDir=-" "PONG" "'$actual'"
echo "PASS: the default liveness probe finds varnishd in the working directory of the Pod"
