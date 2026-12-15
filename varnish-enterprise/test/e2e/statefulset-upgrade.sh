#!/usr/bin/env bash
#
# Checks that a StatefulSet with persistence can be upgraded. Kubernetes does
# not allow updating volumeClaimTemplates, and only a real API server enforces
# that: this uses the current kubectl context, and works in its own namespace.
# Pods are never waited to be ready, no image or license is needed.
#
# The first release is installed from the last published chart whose claim
# templates changed with every version, to check the documented way out of it.
# That chart is pulled from the registry, so this needs network access.
#
# Requires helm, jq, and kubectl 1.31 or later (for "wait --for=create").
#
# Usage: statefulset-upgrade.sh
set -euo pipefail

CHART_DIR=$(
  cd "$(dirname "$0")/../.." || exit 1
  pwd -P
)

RELEASE=e2e-sts
NAMESPACE=e2e-statefulset-upgrade
STATEFULSET="$RELEASE-varnish-enterprise"
POD="$STATEFULSET-0"
PREFIX_VERSION=1.11.0
FORBIDDEN="updates to statefulset spec for fields other than"

cleanup() {
  helm uninstall "$RELEASE" --namespace "$NAMESPACE" >/dev/null 2>&1 || true
  kubectl delete namespace "$NAMESPACE" --ignore-not-found >/dev/null 2>&1 || true
  rm -rf "$tmp"
}

# The namespace is deleted on exit, so only work in one created here: this
# fails if it already exists, or if the cluster cannot be reached.
kubectl create namespace "$NAMESPACE" >/dev/null
tmp=$(mktemp -d)
trap cleanup EXIT

# install_chart CHART: installs or upgrades the release with the given chart.
install_chart() {
  helm upgrade --install "$RELEASE" "$1" \
    --namespace "$NAMESPACE" \
    --set server.kind=StatefulSet \
    --set server.replicas=1 \
    --set server.mse.persistence.enabled=true \
    --set server.agent.enabled=true \
    --set server.secret=e2e \
    --set server.agent.persistence.enabled=true \
    --set server.agent.persistence.storageSize=1G >/dev/null
}

# deploy VERSION APP_VERSION: packages the chart of this repository as the
# given versions, as a release would, and installs it.
deploy() {
  helm package "$CHART_DIR" --version "$1" --app-version "$2" \
    --destination "$tmp" >/dev/null 2> >(grep -v 'symbolic link' >&2)
  install_chart "$tmp/varnish-enterprise-$1.tgz"
}

statefulset() {
  kubectl get statefulset "$STATEFULSET" --namespace "$NAMESPACE" "$@"
}

chart_label() {
  statefulset -o jsonpath='{.metadata.labels.helm\.sh/chart}'
}

claim_label_keys() {
  statefulset -o json |
    jq -c '[.spec.volumeClaimTemplates[].metadata.labels | keys] | add | unique'
}

# Both print nothing when there is no such pod.
pod_uid() {
  kubectl get pod "$POD" --namespace "$NAMESPACE" --ignore-not-found \
    -o jsonpath='{.metadata.uid}'
}

pod_owner() {
  kubectl get pod "$POD" --namespace "$NAMESPACE" --ignore-not-found \
    -o jsonpath='{.metadata.ownerReferences[?(@.kind=="StatefulSet")].uid}'
}

claims() {
  kubectl get persistentvolumeclaim --namespace "$NAMESPACE" \
    -o jsonpath='{range .items[*]}{.metadata.name}/{.metadata.uid}{"\n"}{end}' | sort
}

fail() {
  echo "FAIL: $1: expected $2, got $3"
  exit 1
}

# Case 1: a release made with a chart that has version labels in its claim
# templates cannot be upgraded, until the StatefulSet is deleted without its
# pods.
if ! actual=$(helm pull oci://registry-1.docker.io/varnish/varnish-enterprise \
  --version "$PREFIX_VERSION" --destination "$tmp" 2>&1); then
  fail "case 1: pull the $PREFIX_VERSION chart" "a chart" "'$actual'"
fi
install_chart "$tmp/varnish-enterprise-$PREFIX_VERSION.tgz"

kubectl wait --for=create "pod/$POD" --namespace "$NAMESPACE" --timeout=120s >/dev/null
uid=$(pod_uid)
pvcs=$(claims)
actual=$(echo "$pvcs" | grep -c . || true)
[ "$actual" = 2 ] || fail "case 1: install creates the claims" "2 claims" "$actual"

if actual=$(deploy 9.9.1 e2e-1 2>&1); then
  fail "case 1: upgrade from $PREFIX_VERSION is refused" "an error" "a successful upgrade"
fi
[[ "$actual" == *"$FORBIDDEN"* ]] ||
  fail "case 1: upgrade from $PREFIX_VERSION is refused" "'$FORBIDDEN'" "'$actual'"

statefulset >/dev/null
kubectl delete statefulset "$STATEFULSET" --namespace "$NAMESPACE" --cascade=orphan >/dev/null
actual=$(pod_uid)
[ "$actual" = "$uid" ] || fail "case 1: pod is kept without its StatefulSet" "$uid" "$actual"

deploy 9.9.1 e2e-1
actual=$(chart_label)
[ "$actual" = "varnish-enterprise-9.9.1" ] ||
  fail "case 1: upgrade is applied" "varnish-enterprise-9.9.1" "$actual"
# The pod is taken back by the controller, shortly after the upgrade.
expected=$(statefulset -o jsonpath='{.metadata.uid}')
for _ in $(seq 60); do
  actual=$(pod_owner)
  [ "$actual" = "$expected" ] && break
  sleep 1
done
[ "$actual" = "$expected" ] ||
  fail "case 1: pod is taken back by the new StatefulSet" "owner $expected" "'$actual'"
actual=$(pod_uid)
[ "$actual" = "$uid" ] || fail "case 1: pod is not recreated" "$uid" "'$actual'"
actual=$(claims)
[ "$actual" = "$pvcs" ] || fail "case 1: claims are kept" "$pvcs" "$actual"
expected='["app.kubernetes.io/instance","app.kubernetes.io/name"]'
actual=$(claim_label_keys)
[ "$actual" = "$expected" ] ||
  fail "case 1: claim templates only have selector labels" "$expected" "$actual"
echo "PASS: case 1: upgrade from $PREFIX_VERSION after deleting the StatefulSet"

# Case 2: from there, a chart and Varnish version bump is a plain upgrade.
deploy 9.9.2 e2e-2
actual=$(chart_label)
[ "$actual" = "varnish-enterprise-9.9.2" ] ||
  fail "case 2: version bump is applied" "varnish-enterprise-9.9.2" "$actual"
echo "PASS: case 2: upgrade across a version bump"
