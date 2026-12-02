#!/usr/bin/env bats

load _helpers

@test "HorizontalPodAutoscaler: disabled by default" {
    cd "$(chart_dir)"
    run --separate-stderr helm template \
        --namespace default \
        --show-only templates/hpa.yaml \
        .
    [ "$status" -ne 0 ]
    [[ "$stderr" == *"could not find template"* ]]
}

@test "HorizontalPodAutoscaler: inherits minReplicas from replicas " {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.autoscaling.enabled=true' \
        --set 'server.autoscaling.minReplicas=null' \
        --set 'server.replicas=2' \
        --set 'server.autoscaling.maxReplicas=10' \
        --namespace default \
        --show-only templates/hpa.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 'length > 0' |
        tee -a /dev/stderr)
    [ "${actual}" == "true" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.minReplicas' |
        tee -a /dev/stderr)
    [ "${actual}" == "2" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.maxReplicas' |
        tee -a /dev/stderr)
    [ "${actual}" == "10" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.maxReplicas | type' |
        tee -a /dev/stderr)
    [ "${actual}" == "!!int" ]
}

@test "HorizontalPodAutoscaler: minReplicas defaults to replicas" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.autoscaling.enabled=true' \
        --set 'server.replicas=3' \
        --namespace default \
        --show-only templates/hpa.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.minReplicas' |
        tee -a /dev/stderr)
    [ "${actual}" == "3" ]
}

@test "HorizontalPodAutoscaler: fails when replicas is 0 and minReplicas is null" {
    cd "$(chart_dir)"

    run --separate-stderr helm template \
        --set 'server.autoscaling.enabled=true' \
        --set 'server.replicas=0' \
        --namespace default \
        --show-only templates/hpa.yaml \
        .
    [ "$status" -ne 0 ]
    [[ "$stderr" == *"'server.replicas' (0) is used as the HorizontalPodAutoscaler minimum and must be at least 1"* ]]
}

@test "HorizontalPodAutoscaler: fails when replicas is above maxReplicas and minReplicas is null" {
    cd "$(chart_dir)"

    run --separate-stderr helm template \
        --set 'server.autoscaling.enabled=true' \
        --set 'server.replicas=200' \
        --namespace default \
        --show-only templates/hpa.yaml \
        .
    [ "$status" -ne 0 ]
    [[ "$stderr" == *"'server.replicas' (200) is used as the HorizontalPodAutoscaler minimum and is above 'server.autoscaling.maxReplicas' (100)"* ]]
}

@test "HorizontalPodAutoscaler: fails when minReplicas is above maxReplicas" {
    cd "$(chart_dir)"

    run --separate-stderr helm template \
        --set 'server.autoscaling.enabled=true' \
        --set 'server.autoscaling.minReplicas=5' \
        --set 'server.autoscaling.maxReplicas=4' \
        --namespace default \
        --show-only templates/hpa.yaml \
        .
    [ "$status" -ne 0 ]
    [[ "$stderr" == *"'server.autoscaling.minReplicas' (5) is above 'server.autoscaling.maxReplicas' (4)"* ]]
}

@test "HorizontalPodAutoscaler: an explicit minReplicas ignores replicas" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.autoscaling.enabled=true' \
        --set 'server.replicas=200' \
        --set 'server.autoscaling.minReplicas=0' \
        --namespace default \
        --show-only templates/hpa.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.minReplicas' |
        tee -a /dev/stderr)
    [ "${actual}" == "0" ]
}

@test "HorizontalPodAutoscaler: can be enabled with minReplicas and maxReplicas" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.autoscaling.enabled=true' \
        --set 'server.autoscaling.minReplicas=2' \
        --set 'server.autoscaling.maxReplicas=10' \
        --namespace default \
        --show-only templates/hpa.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 'length > 0' |
        tee -a /dev/stderr)
    [ "${actual}" == "true" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.minReplicas' |
        tee -a /dev/stderr)
    [ "${actual}" == "2" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.maxReplicas' |
        tee -a /dev/stderr)
    [ "${actual}" == "10" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.maxReplicas | type' |
        tee -a /dev/stderr)
    [ "${actual}" == "!!int" ]
}

@test "HorizontalPodAutoscaler/behavior: can be set" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.autoscaling.enabled=true' \
        --set "server.autoscaling.behavior.scaleDown.policies[0].type=Pods" \
        --set "server.autoscaling.behavior.scaleDown.policies[0].value=4" \
        --set "server.autoscaling.behavior.scaleDown.policies[0].periodSeconds=60" \
        --namespace default \
        --show-only templates/hpa.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.behavior' |
        tee -a /dev/stderr)
    [ "${actual}" == '{"scaleDown":{"policies":[{"periodSeconds":60,"type":"Pods","value":4}]}}' ]
}

@test "HorizontalPodAutoscaler/metrics: can be set" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.autoscaling.enabled=true' \
        --set "server.autoscaling.metrics[0].type=Resource" \
        --set "server.autoscaling.metrics[0].resource.name=cpu" \
        --set "server.autoscaling.metrics[0].resource.target.type=Utilization" \
        --set "server.autoscaling.metrics[0].resource.target.averageUtilization=50" \
        --namespace default \
        --show-only templates/hpa.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.metrics' |
        tee -a /dev/stderr)
    [ "${actual}" == '[{"resource":{"name":"cpu","target":{"averageUtilization":50,"type":"Utilization"}},"type":"Resource"}]' ]
}

