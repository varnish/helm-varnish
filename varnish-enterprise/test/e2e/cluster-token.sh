#!/usr/bin/env bash
#
# Checks that the auto-generated cluster token survives upgrades. The chart
# reads the existing Secret with "lookup", which "helm template" cannot do, so
# this needs a real cluster: it uses the current kubectl context, and works in
# its own namespace. Pods are never waited for, no image or license is needed.
#
# Usage: cluster-token.sh
set -euo pipefail

CHART_DIR=$(
  cd "$(dirname "$0")/../.." || exit 1
  pwd -P
)

RELEASE=e2e-token
NAMESPACE=e2e-cluster-token
SECRET="$RELEASE-varnish-enterprise-cluster-secret"

cleanup() {
  helm uninstall "$RELEASE" --namespace "$NAMESPACE" >/dev/null 2>&1 || true
  kubectl delete namespace "$NAMESPACE" --ignore-not-found >/dev/null 2>&1 || true
}

# The namespace is deleted on exit, so never start from one that is not ours.
if kubectl get namespace "$NAMESPACE" >/dev/null 2>&1; then
  echo "namespace $NAMESPACE already exists in context $(kubectl config current-context), refusing to run" >&2
  exit 1
fi
trap cleanup EXIT

deploy() {
  helm upgrade --install "$RELEASE" "$CHART_DIR" \
    --namespace "$NAMESPACE" --create-namespace \
    --set cluster.enabled=true "$@" >/dev/null 2> >(grep -v 'symbolic link' >&2)
}

token() {
  kubectl get secret "$SECRET" --namespace "$NAMESPACE" -o jsonpath='{.data.token}'
}

fail() {
  echo "FAIL: $1: expected $2, got $3"
  exit 1
}

deploy
t1=$(token)
[ -n "$t1" ] || fail "case 1: install creates a token" "a token" "nothing"

deploy
actual=$(token)
[ "$actual" = "$t1" ] || fail "case 1: token is kept on upgrade" "$t1" "$actual"
echo "PASS: case 1: token is kept on upgrade"

deploy --set cluster.trace=true
actual=$(token)
[ "$actual" = "$t1" ] || fail "case 2: token is kept when values change" "$t1" "$actual"
echo "PASS: case 2: token is kept when values change"

kubectl patch secret "$SECRET" --namespace "$NAMESPACE" --type=json \
  -p '[{"op":"remove","path":"/data/token"}]' >/dev/null
deploy
actual=$(token | base64 -d)
[[ "$actual" =~ ^[a-zA-Z0-9]{20}$ ]] ||
  fail "case 3: missing token is regenerated" "20 alphanumeric characters" "'$actual'"
echo "PASS: case 3: missing token is regenerated"
