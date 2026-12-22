#!/usr/bin/env bash
#
# Renders the chart once per values file in ../golden/values/ and validates
# the output against the Kubernetes JSON schemas with kubeconform. It validates
# fresh renders, not ../golden/expected/, which holds version placeholders.
#
# Usage: run.sh [values-file...]
#   values-file  validate these instead of ../golden/values/*.yaml
#
# KUBECONFORM_CACHE, when set, is a directory where schemas are cached.
set -euo pipefail

TEST_DIR=$(
  cd "$(dirname "$0")" || exit 1
  pwd -P
)
CHART_DIR=$(
  cd "$TEST_DIR/../.." || exit 1
  pwd -P
)

# Same version as test/golden/run.sh.
KUBE_VERSION=1.33.0
# Schemas are read from a commit of yannh/kubernetes-json-schema rather than
# from its master branch, so that a run always validates against the same files.
SCHEMA_COMMIT=8f3a9bddccbbf525cf0ec3580f752659011e1fa8
SCHEMA_LOCATION="https://raw.githubusercontent.com/yannh/kubernetes-json-schema/$SCHEMA_COMMIT/"'{{.NormalizedKubernetesVersion}}-standalone{{.StrictSuffix}}/{{.ResourceKind}}{{.KindSuffix}}.json'

if ! command -v kubeconform >/dev/null; then
  echo "kubeconform not found in PATH" >&2
  exit 1
fi

if [ $# -gt 0 ]; then
  files=("$@")
else
  files=("$CHART_DIR"/test/golden/values/*.yaml)
fi

args=(-strict -summary -kubernetes-version "$KUBE_VERSION" -schema-location "$SCHEMA_LOCATION")
if [ -n "${KUBECONFORM_CACHE:-}" ]; then
  mkdir -p "$KUBECONFORM_CACHE"
  args+=(-cache "$KUBECONFORM_CACHE")
fi

failed=0
for values in "${files[@]}"; do
  name=$(basename "$values")

  if ! rendered=$(helm template golden "$CHART_DIR" \
    --namespace default \
    --kube-version "$KUBE_VERSION" \
    --values "$values" 2> >(grep -v 'symbolic link' >&2)); then
    echo "FAIL $name: helm template failed"
    failed=1
    continue
  fi

  if printf '%s\n' "$rendered" | kubeconform "${args[@]}" -; then
    echo "ok $name"
  else
    echo "FAIL $name: rendered manifests are not valid"
    failed=1
  fi
done

exit $failed
