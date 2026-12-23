#!/usr/bin/env bats

load _helpers

@test "PodDisruptionBudget: disabled by default" {
    cd "$(chart_dir)"
    run --separate-stderr helm template \
        --namespace default \
        --show-only templates/pdb.yaml \
        .
    [ "$status" -ne 0 ]
    [[ "$stderr" == *"could not find template"* ]]
}

@test "PodDisruptionBudget: can be enabled with minAvailable" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.pdb.enabled=true' \
        --set 'server.pdb.minAvailable=30%' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 'length > 0' |
        tee -a /dev/stderr)
    [ "${actual}" == "true" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.minAvailable' |
        tee -a /dev/stderr)
    [ "${actual}" == "30%" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.minAvailable | type' |
        tee -a /dev/stderr)
    [ "${actual}" == "!!str" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.maxUnavailable' |
        tee -a /dev/stderr)
    [ "${actual}" == "null" ]
}

# Kubernetes only accept minAvailable as a string only for percent.
@test "PodDisruptionBudget: can be enabled with minAvailable as a number" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.pdb.enabled=true' \
        --set 'server.pdb.minAvailable=5' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 'length > 0' |
        tee -a /dev/stderr)
    [ "${actual}" == "true" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.minAvailable' |
        tee -a /dev/stderr)
    [ "${actual}" == "5" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.minAvailable | type' |
        tee -a /dev/stderr)
    [ "${actual}" == "!!int" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.maxUnavailable' |
        tee -a /dev/stderr)
    [ "${actual}" == "null" ]
}

@test "PodDisruptionBudget: can be enabled with maxUnavailable" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.pdb.enabled=true' \
        --set 'server.pdb.maxUnavailable=30%' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 'length > 0' |
        tee -a /dev/stderr)
    [ "${actual}" == "true" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.minAvailable' |
        tee -a /dev/stderr)
    [ "${actual}" == "null" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.maxUnavailable' |
        tee -a /dev/stderr)
    [ "${actual}" == "30%" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.maxUnavailable | type' |
        tee -a /dev/stderr)
    [ "${actual}" == "!!str" ]
}

# Kubernetes only accept maxUnavailable as a string only for percent.
@test "PodDisruptionBudget: can be enabled with maxUnavailable as a number" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.pdb.enabled=true' \
        --set 'server.pdb.maxUnavailable=5' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 'length > 0' |
        tee -a /dev/stderr)
    [ "${actual}" == "true" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.minAvailable' |
        tee -a /dev/stderr)
    [ "${actual}" == "null" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.maxUnavailable' |
        tee -a /dev/stderr)
    [ "${actual}" == "5" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.maxUnavailable | type' |
        tee -a /dev/stderr)
    [ "${actual}" == "!!int" ]
}

@test "PodDisruptionBudget: cannot be enabled without minAvailable or maxUnavailable" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.pdb.enabled=true' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || true) 2>&1 |
        tee -a /dev/stderr)
    [[ "${actual}" == *"'server.pdb.minAvailable' or 'server.pdb.maxUnavailable' must be set"* ]]
}

@test "PodDisruptionBudget: can be enabled with maxUnavailable set to 0" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.pdb.enabled=true' \
        --set 'server.pdb.maxUnavailable=0' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.maxUnavailable' |
        tee -a /dev/stderr)
    [ "${actual}" == "0" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.maxUnavailable | type' |
        tee -a /dev/stderr)
    [ "${actual}" == "!!int" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.minAvailable' |
        tee -a /dev/stderr)
    [ "${actual}" == "null" ]
}

# --set-json gives a float64, as a values file does.
@test "PodDisruptionBudget: can be enabled with minAvailable set to 0" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.pdb.enabled=true' \
        --set-json 'server.pdb.minAvailable=0' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.minAvailable' |
        tee -a /dev/stderr)
    [ "${actual}" == "0" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.minAvailable | type' |
        tee -a /dev/stderr)
    [ "${actual}" == "!!int" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.maxUnavailable' |
        tee -a /dev/stderr)
    [ "${actual}" == "null" ]
}

@test "PodDisruptionBudget: cannot be enabled with both minAvailable and maxUnavailable" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.pdb.enabled=true' \
        --set 'server.pdb.minAvailable=1' \
        --set 'server.pdb.maxUnavailable=1' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || true) 2>&1 |
        tee -a /dev/stderr)
    [[ "${actual}" == *"only one of 'server.pdb.minAvailable' and 'server.pdb.maxUnavailable' can be set"* ]]
    [[ "${actual}" != *"kind: PodDisruptionBudget"* ]]
}

@test "PodDisruptionBudget: cannot be enabled with both minAvailable and maxUnavailable set to 0" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.pdb.enabled=true' \
        --set 'server.pdb.minAvailable=0' \
        --set-json 'server.pdb.maxUnavailable=0' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || true) 2>&1 |
        tee -a /dev/stderr)
    [[ "${actual}" == *"only one of 'server.pdb.minAvailable' and 'server.pdb.maxUnavailable' can be set"* ]]
    [[ "${actual}" != *"kind: PodDisruptionBudget"* ]]
}

# Before 0 was accepted it meant "unset", so the values of an installed release
# can carry it next to the other key: they keep rendering the same object.
@test "PodDisruptionBudget: 0 next to the other value is ignored" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.pdb.enabled=true' \
        --set 'server.pdb.minAvailable=1' \
        --set-json 'server.pdb.maxUnavailable=0' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec | pick(["minAvailable", "maxUnavailable"])' |
        tee -a /dev/stderr)
    [ "${actual}" == '{"minAvailable":1}' ]

    local object=$((helm template \
        --set 'server.pdb.enabled=true' \
        --set 'server.pdb.minAvailable=0' \
        --set 'server.pdb.maxUnavailable=25%' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec | pick(["minAvailable", "maxUnavailable"])' |
        tee -a /dev/stderr)
    [ "${actual}" == '{"maxUnavailable":"25%"}' ]
}

@test "PodDisruptionBudget: an empty string next to the other value is unset" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.pdb.enabled=true' \
        --set 'server.pdb.minAvailable=1' \
        --set 'server.pdb.maxUnavailable=' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec' |
        tee -a /dev/stderr)
    [[ "${actual}" == *'"minAvailable":1'* ]]
    [[ "${actual}" != *'maxUnavailable'* ]]
}

@test "PodDisruptionBudget: null next to the other value is unset" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.pdb.enabled=true' \
        --set-json 'server.pdb.minAvailable=null' \
        --set 'server.pdb.maxUnavailable=1' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec' |
        tee -a /dev/stderr)
    [[ "${actual}" == *'"maxUnavailable":1'* ]]
    [[ "${actual}" != *'minAvailable'* ]]
}

@test "PodDisruptionBudget: a boolean is rejected" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.pdb.enabled=true' \
        --set-json 'server.pdb.minAvailable=true' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || true) 2>&1 |
        tee -a /dev/stderr)
    [[ "${actual}" == *"'server.pdb.minAvailable' must be a number or a string"* ]]
    [[ "${actual}" != *"kind: PodDisruptionBudget"* ]]
}

@test "PodDisruptionBudget: a list is rejected" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.pdb.enabled=true' \
        --set 'server.pdb.minAvailable=1' \
        --set-json 'server.pdb.maxUnavailable=[1]' \
        --namespace default \
        --show-only templates/pdb.yaml \
        . || true) 2>&1 |
        tee -a /dev/stderr)
    [[ "${actual}" == *"'server.pdb.maxUnavailable' must be a number or a string"* ]]
    [[ "${actual}" != *"kind: PodDisruptionBudget"* ]]
}
