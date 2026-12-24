#!/usr/bin/env bash
#
# Checks that a running release made with the last published chart and default
# values can be upgraded to the chart of this repository: helm upgrade alone,
# nothing deleted by hand, varnishd answers on its admin interface with the
# secret generated in the Pod, and "helm test" passes.
#
# This uses the current kubectl context, and works in its own namespace. Pods
# do start here: the cluster must be able to pull the Varnish Cache image, and
# needs two schedulable nodes, as with default values two Pods of a release
# never share a node, and the new Pod starts before the old one stops.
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
