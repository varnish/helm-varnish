#!/usr/bin/env bash
#
# Checks that a release made with the last published chart can be upgraded to
# the chart of this repository. This uses the current kubectl context, and
# works in its own namespace. Pods are never waited to be ready, no image or
# license is needed: what is checked is what the API server accepts and what
# is left in the namespace. The Varnish Cache chart has the same test with a
# real rollout, as its image is public.
#
# The published chart is pulled from the registry, so this needs network
# access.
#
# Requires helm, jq, yq, and kubectl 1.31 or later (for "wait --for=create").
#
# Usage: upgrade-from-1.11.0.sh
set -euo pipefail

CHART_DIR=$(
  cd "$(dirname "$0")/../.." || exit 1
  pwd -P
)

NAMESPACE=e2e-upgrade-from-1-11-0
FROM_VERSION=1.11.0
FORBIDDEN="updates to statefulset spec for fields other than"
SECRET_INIT=varnish-enterprise-secret
SECRET_FILE=/etc/varnish/shared/secret

cleanup() {
  for release in e2e-up-deploy e2e-up-sts; do
    helm uninstall "$release" --namespace "$NAMESPACE" >/dev/null 2>&1 || true
  done
  kubectl delete namespace "$NAMESPACE" --ignore-not-found >/dev/null 2>&1 || true
  rm -rf "$tmp"
}

# The namespace is deleted on exit, so only work in one created here: this
# fails if it already exists, or if the cluster cannot be reached.
tmp=
kubectl create namespace "$NAMESPACE" >/dev/null
trap cleanup EXIT
tmp=$(mktemp -d)

fail() {
  echo "FAIL: $1: expected $2, got $3"
  exit 1
}

# deploy RELEASE CHART [HELM ARGUMENTS]: installs or upgrades the release with
# the given chart. The chart of this repository has symbolic links, helm warns
# about each of them.
deploy() {
  local release=$1 chart=$2
  shift 2
  helm upgrade --install "$release" "$chart" --namespace "$NAMESPACE" "$@" \
    >/dev/null 2> >(grep -v 'symbolic link' >&2)
}

get() {
  kubectl get --namespace "$NAMESPACE" "$@"
}

if ! actual=$(helm pull oci://registry-1.docker.io/varnish/varnish-enterprise \
  --version "$FROM_VERSION" --destination "$tmp" 2>&1); then
  fail "pull the $FROM_VERSION chart" "a chart" "'$actual'"
fi
FROM_CHART="$tmp/varnish-enterprise-$FROM_VERSION.tgz"
TO_LABEL="varnish-enterprise-$(yq -r '.version' "$CHART_DIR/Chart.yaml")"

# Case 1: a Deployment with default values is upgraded in place, with nothing
# to delete.
RELEASE=e2e-up-deploy
DEPLOYMENT="$RELEASE-varnish-enterprise"

deploy "$RELEASE" "$FROM_CHART"
uid=$(get deployment "$DEPLOYMENT" -o jsonpath='{.metadata.uid}')
[ -n "$uid" ] || fail "case 1: install creates the Deployment" "a uid" "nothing"

if ! actual=$(deploy "$RELEASE" "$CHART_DIR" 2>&1); then
  fail "case 1: upgrade from $FROM_VERSION" "a successful upgrade" "'$actual'"
fi
actual=$(get deployment "$DEPLOYMENT" -o jsonpath='{.metadata.uid}')
[ "$actual" = "$uid" ] || fail "case 1: Deployment is not recreated" "$uid" "'$actual'"
# The default Service type went from NodePort to ClusterIP: the Service is
# patched in place and Kubernetes releases its node ports.
actual=$(get service "$DEPLOYMENT" -o jsonpath='{.spec.type}')
[ "$actual" = ClusterIP ] ||
  fail "case 1: Service type after the upgrade" "ClusterIP" "'$actual'"
actual=$(get service "$DEPLOYMENT" -o jsonpath='{.spec.ports[*].nodePort}')
[ -z "$actual" ] || fail "case 1: node ports are released" "nothing" "'$actual'"
actual=$(get deployment "$DEPLOYMENT" -o jsonpath='{.metadata.labels.helm\.sh/chart}')
[ "$actual" = "$TO_LABEL" ] || fail "case 1: upgrade is applied" "$TO_LABEL" "'$actual'"
actual=$(get deployment "$DEPLOYMENT" \
  -o jsonpath='{.spec.template.spec.initContainers[0].name}')
[ "$actual" = "$SECRET_INIT" ] ||
  fail "case 1: the secret init container comes first" "$SECRET_INIT" "'$actual'"
actual=$(get deployment "$DEPLOYMENT" -o json |
  jq -r '.spec.template.spec.containers[]
    | select(.name == "varnish-enterprise")
    | .command | .[index("-S") + 1]')
[ "$actual" = "$SECRET_FILE" ] ||
  fail "case 1: varnishd reads the generated secret" "$SECRET_FILE" "'$actual'"
# Pods do not start here: the Varnish Cache chart has the same probe, and runs it.
actual=$(get deployment "$DEPLOYMENT" -o json |
  jq -c '.spec.template.spec.containers[]
    | select(.name == "varnish-enterprise")
    | .livenessProbe.exec.command')
expected='["/bin/sh","-c","exec varnishadm -n \"$VARNISH_WORKDIR\" ping"]'
[ "$actual" = "$expected" ] ||
  fail "case 1: default liveness probe" "$expected" "'$actual'"
echo "PASS: case 1: upgrade of a Deployment with default values from $FROM_VERSION"

# Case 2: a StatefulSet with MSE4 and agent persistence. The claim templates
# of 1.11.0 have version labels, so the upgrade is refused until the
# StatefulSet is deleted without its pods. That is the only manual step, and
# it is needed only once. The values are those of 1.11.0: server.secret was
# required by the agent, and is now ignored.
RELEASE=e2e-up-sts
STATEFULSET="$RELEASE-varnish-enterprise"
POD="$STATEFULSET-0"
CHART_SECRET="$STATEFULSET-secret"
VALUES=(
  --set server.kind=StatefulSet
  --set server.replicas=1
  --set server.mse4.enabled=true
  --set server.mse4.persistence.enabled=true
  --set server.agent.enabled=true
  --set server.secret=e2e
  --set server.agent.persistence.enabled=true
  --set server.agent.persistence.storageSize=1G
)

# Prints nothing when there is no such pod.
pod_uid() {
  get pod "$POD" --ignore-not-found -o jsonpath='{.metadata.uid}'
}

claims() {
  get persistentvolumeclaim \
    -o jsonpath='{range .items[*]}{.metadata.name}/{.metadata.uid}{"\n"}{end}' | sort
}

deploy "$RELEASE" "$FROM_CHART" "${VALUES[@]}"
kubectl wait --for=create "pod/$POD" --namespace "$NAMESPACE" --timeout=120s >/dev/null
uid=$(pod_uid)
pvcs=$(claims)
actual=$(echo "$pvcs" | grep -c . || true)
[ "$actual" = 2 ] || fail "case 2: install creates the claims" "2 claims" "$actual"
actual=$(get secret "$CHART_SECRET" --ignore-not-found -o name)
[ "$actual" = "secret/$CHART_SECRET" ] ||
  fail "case 2: $FROM_VERSION creates a Secret for server.secret" "secret/$CHART_SECRET" "'$actual'"

if actual=$(deploy "$RELEASE" "$CHART_DIR" "${VALUES[@]}" 2>&1); then
  fail "case 2: upgrade from $FROM_VERSION is refused" "an error" "a successful upgrade"
fi
[[ "$actual" == *"$FORBIDDEN"* ]] ||
  fail "case 2: upgrade from $FROM_VERSION is refused" "'$FORBIDDEN'" "'$actual'"

# The only command of this case that changes the cluster, other than helm.
kubectl delete statefulset "$STATEFULSET" --namespace "$NAMESPACE" --cascade=orphan >/dev/null

if ! actual=$(deploy "$RELEASE" "$CHART_DIR" "${VALUES[@]}" 2>&1); then
  fail "case 2: upgrade after deleting the StatefulSet" "a successful upgrade" "'$actual'"
fi
actual=$(get statefulset "$STATEFULSET" -o jsonpath='{.metadata.labels.helm\.sh/chart}')
[ "$actual" = "$TO_LABEL" ] || fail "case 2: upgrade is applied" "$TO_LABEL" "'$actual'"
# The pod never gets ready here, so the new StatefulSet does not replace it.
actual=$(pod_uid)
[ "$actual" = "$uid" ] || fail "case 2: pod is not deleted" "$uid" "'$actual'"
actual=$(claims)
[ "$actual" = "$pvcs" ] || fail "case 2: claims are kept" "$pvcs" "$actual"
actual=$(get secret "$CHART_SECRET" --ignore-not-found -o name)
[ -z "$actual" ] || fail "case 2: the chart Secret is removed" "nothing" "'$actual'"
expected="[\"$SECRET_INIT\",\"mse4-config\",\"init-agent\"]"
actual=$(get statefulset "$STATEFULSET" -o json |
  jq -c '[.spec.template.spec.initContainers[].name]')
[ "$actual" = "$expected" ] ||
  fail "case 2: the secret init container comes first" "$expected" "$actual"
echo "PASS: case 2: upgrade of a StatefulSet from $FROM_VERSION after deleting it"

# Case 3: from there, the next upgrade needs no manual step.
if ! actual=$(deploy "$RELEASE" "$CHART_DIR" "${VALUES[@]}" \
  --set server.podAnnotations.e2e=again 2>&1); then
  fail "case 3: second upgrade" "a successful upgrade" "'$actual'"
fi
actual=$(get statefulset "$STATEFULSET" \
  -o jsonpath='{.spec.template.metadata.annotations.e2e}')
[ "$actual" = "again" ] || fail "case 3: second upgrade is applied" "again" "'$actual'"
actual=$(claims)
[ "$actual" = "$pvcs" ] || fail "case 3: claims are kept" "$pvcs" "$actual"
echo "PASS: case 3: second upgrade of the StatefulSet with no manual step"
