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
        --set 'server.autoscaling.minReplicas=-' \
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

@test "HorizontalPodAutoscaler/behavior: can be set as templated string" {
    cd "$(chart_dir)"

    local behavior="
scaleDown:
  policies:
    - type: Pods
      value: {{ 4 }}
      periodSeconds: {{ 60 }}"

    local object=$((helm template \
        --set 'server.autoscaling.enabled=true' \
        --set "server.autoscaling.behavior=$behavior" \
        --namespace default \
        --show-only templates/hpa.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.behavior' |
        tee -a /dev/stderr)
    [ "${actual}" == '{"scaleDown":{"policies":[{"type":"Pods","value":4,"periodSeconds":60}]}}' ]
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

@test "HorizontalPodAutoscaler/metrics: can be set as templated string" {
    cd "$(chart_dir)"

    local metrics="
- type: Resources
  resource:
    name: cpu
    target:
      type: Utilization
      averageUtilization: {{ 50 }}"

    local object=$((helm template \
        --set 'server.autoscaling.enabled=true' \
        --set "server.autoscaling.metrics=$metrics" \
        --namespace default \
        --show-only templates/hpa.yaml \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.metrics' |
        tee -a /dev/stderr)
    [ "${actual}" == '[{"type":"Resources","resource":{"name":"cpu","target":{"type":"Utilization","averageUtilization":50}}}]' ]
}

@test "HorizontalPodAutoscaler: fails for a DaemonSet" {
    cd "$(chart_dir)"

    run --separate-stderr helm template \
        --set 'server.kind=DaemonSet' \
        --set 'server.autoscaling.enabled=true' \
        --set 'server.autoscaling.maxReplicas=3' \
        --namespace default \
        --show-only templates/hpa.yaml \
        .
    [ "$status" -ne 0 ]
    [[ "$stderr" == *"'server.autoscaling.enabled' cannot be enabled when 'server.kind' is 'DaemonSet'"* ]]
    [[ "$output" != *"HorizontalPodAutoscaler"* ]]
}

@test "HorizontalPodAutoscaler: apiVersion is autoscaling/v2" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.autoscaling.enabled=true' \
        --kube-version 1.23.0 \
        --namespace default \
        --show-only templates/hpa.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.apiVersion' | tee -a /dev/stderr)
    [ "${actual}" == "autoscaling/v2" ]
}
