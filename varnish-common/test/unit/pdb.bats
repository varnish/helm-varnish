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

    run helm template \
        --set 'server.pdb.enabled=true' \
        --namespace default \
        --show-only templates/pdb.yaml \
        .
    echo "${output}" >&2
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"'server.pdb.minAvailable' or 'server.pdb.maxUnavailable' must be set"* ]]
}

@test "PodDisruptionBudget: accepts 0" {
    schema_accepts --set 'server.pdb.enabled=true' --set 'server.pdb.maxUnavailable=0' --show-only templates/pdb.yaml
    [[ "${output}" == *"maxUnavailable: 0"* ]]
    schema_accepts --set 'server.pdb.enabled=true' --set 'server.pdb.minAvailable=0' --show-only templates/pdb.yaml
    [[ "${output}" == *"minAvailable: 0"* ]]
}

@test "PodDisruptionBudget: fails when both minAvailable and maxUnavailable are set" {
    schema_template --set 'server.pdb.enabled=true' --set 'server.pdb.minAvailable=1' --set 'server.pdb.maxUnavailable=1'
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"only one of 'server.pdb.minAvailable' and 'server.pdb.maxUnavailable' can be set"* ]]
}

@test "PodDisruptionBudget: rejects negative numbers" {
    schema_rejects "at '/server/pdb/minAvailable'" --set 'server.pdb.enabled=true' --set 'server.pdb.minAvailable=-1'
}

@test "PodDisruptionBudget: rejects strings that are not percentages" {
    local v
    for v in 1 150% abc; do
        schema_rejects "at '/server/pdb/minAvailable'" --set 'server.pdb.enabled=true' --set-string "server.pdb.minAvailable=${v}"
    done
    schema_rejects "at '/server/pdb/maxUnavailable'" --set 'server.pdb.enabled=true' --set 'server.pdb.maxUnavailable='
    schema_accepts --set 'server.pdb.enabled=true' --set 'server.pdb.maxUnavailable=100%' --show-only templates/pdb.yaml
}
