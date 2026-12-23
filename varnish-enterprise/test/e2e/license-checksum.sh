#!/usr/bin/env bash
#
# Checks that the Pod template carries a checksum of the license, so that the
# Pods restart on the first upgrade after the license Secret changed. The chart
# reads the Secret with "lookup", which "helm template" cannot do, so this
# needs a real cluster: it uses the current kubectl context, and works in its
# own namespace. Pods are never waited for, no image or license is needed.
#
# Usage: license-checksum.sh
set -euo pipefail

CHART_DIR=$(
  cd "$(dirname "$0")/../.." || exit 1
  pwd -P
)

RELEASE=e2e-license
NAMESPACE=e2e-license-checksum
SECRET=e2e-license
WORKLOAD="deployment/$RELEASE-varnish-enterprise"

cleanup() {
  helm uninstall "$RELEASE" --namespace "$NAMESPACE" >/dev/null 2>&1 || true
  kubectl delete namespace "$NAMESPACE" --ignore-not-found >/dev/null 2>&1 || true
}

# The namespace is deleted on exit, so only work in one created here: this
# fails if it already exists, or if the cluster cannot be reached.
kubectl create namespace "$NAMESPACE" >/dev/null
trap cleanup EXIT

deploy() {
  helm upgrade --install "$RELEASE" "$CHART_DIR" \
    --namespace "$NAMESPACE" \
    --set server.licenseSecret="$SECRET" "$@" >/dev/null 2> >(grep -v 'symbolic link' >&2)
}

annotation() {
  kubectl get "$WORKLOAD" --namespace "$NAMESPACE" -o json |
    jq -r --arg key "checksum/$RELEASE-license" '.spec.template.metadata.annotations[$key] // ""'
}

# The Pod template, keys sorted: unlike metadata.generation, the Deployment
# controller does not change it when it records the revision.
template() {
  kubectl get "$WORKLOAD" --namespace "$NAMESPACE" -o json | jq -cS '.spec.template'
}

# set_license <content> [<key>=<value>]: creates or replaces the Secret, with
# an optional extra key next to the license.
set_license() {
  kubectl create secret generic "$SECRET" --namespace "$NAMESPACE" \
    --from-literal=varnish-enterprise.lic="$1" ${2:+--from-literal="$2"} \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null
}

# The chart hashes the key as the API returns it, base64 encoded.
expected() {
  kubectl get secret "$SECRET" --namespace "$NAMESPACE" \
    -o jsonpath='{.data.varnish-enterprise\.lic}' | tr -d '\n' | sha256sum | cut -d' ' -f1
}

fail() {
  echo "FAIL: $1: expected $2, got $3"
  exit 1
}

deploy
actual=$(annotation)
[ -z "$actual" ] || fail "case 1: no annotation while the Secret is missing" "nothing" "$actual"
echo "PASS: case 1: no annotation while the Secret is missing"

set_license one
deploy
c1=$(annotation)
want=$(expected)
[ "$c1" = "$want" ] || fail "case 2: annotation is the checksum of the license" "$want" "'$c1'"
echo "PASS: case 2: annotation is the checksum of the license"

t1=$(template)
deploy
actual=$(annotation)
[ "$actual" = "$c1" ] || fail "case 3: annotation is stable" "$c1" "'$actual'"
actual=$(template)
[ "$actual" = "$t1" ] || fail "case 3: upgrade without a change leaves the Pod template alone" "$t1" "'$actual'"
echo "PASS: case 3: nothing changes when the license did not"

set_license one other=x
deploy
actual=$(annotation)
[ "$actual" = "$c1" ] || fail "case 4: another key of the Secret is ignored" "$c1" "'$actual'"
echo "PASS: case 4: another key of the Secret is ignored"

set_license two
deploy
actual=$(annotation)
[ -n "$actual" ] || fail "case 5: annotation follows the license" "a checksum" "nothing"
[ "$actual" != "$c1" ] || fail "case 5: annotation follows the license" "a new checksum" "$c1"
echo "PASS: case 5: annotation follows the license"
