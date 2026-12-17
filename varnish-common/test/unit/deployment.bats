#!/usr/bin/env bats

load _helpers

chart=$(chart_name)

@test "Deployment: enabled by default" {
    cd "$(chart_dir)"
    local actual=$((helm template \
        --namespace default \
        --show-only templates/deployment.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r 'length > 0' | tee -a /dev/stderr)
    [ "${actual}" = "true" ]
}

@test "Deployment: can be disabled" {
    cd "$(chart_dir)"
    run --separate-stderr helm template \
        --set 'server.kind=DaemonSet' \
        --namespace default \
        --show-only templates/deployment.yaml \
        .
    [ "$status" -ne 0 ]
    [[ "$stderr" == *"could not find template"* ]]
}

@test "Deployment/strategy: can be disabled" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=Deployment' \
        --set 'server.strategy=' \
        --namespace default \
        --show-only templates/deployment.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.strategy' | tee -a /dev/stderr)

    [ "${actual}" == "null" ]
}

@test "Deployment/strategy: can be configured" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=Deployment' \
        --set 'server.strategy.type=RollingUpdate' \
        --set 'server.strategy.rollingUpdate.maxUnavailable=1' \
        --namespace default \
        --show-only templates/deployment.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.strategy' | tee -a /dev/stderr)

    [ "${actual}" == '{"rollingUpdate":{"maxUnavailable":1},"type":"RollingUpdate"}' ]
}

@test "Deployment/strategy: can be configured as templated string" {
    cd "$(chart_dir)"

    local strategy='
type: RollingUpdate
rollingUpdate:
  maxUnavailable: {{ 1 }}
'

    local actual=$((helm template \
        --set 'server.kind=Deployment' \
        --set "server.strategy=$strategy" \
        --namespace default \
        --show-only templates/deployment.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.strategy' | tee -a /dev/stderr)

    [ "${actual}" == '{"type":"RollingUpdate","rollingUpdate":{"maxUnavailable":1}}' ]
}

@test "Deployment/updateStrategy: cannot be enabled" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=Deployment' \
        --set 'server.updateStrategy.type=RollingUpdate' \
        --set 'server.updateStrategy.rollingUpdate.maxUnavailable=1' \
        --namespace default \
        --show-only templates/deployment.yaml \
        . || true) 2>&1 |
        tee -a /dev/stderr)

    [[ "${actual}" == *"'server.updateStrategy' cannot be enabled"* ]]
}

@test "Deployment/mse/persistence: cannot be enabled" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    run --separate-stderr helm template \
        --set 'server.kind=Deployment' \
        --set 'server.mse.persistence.enabled=true' \
        --namespace default \
        --show-only templates/deployment.yaml \
        .
    [ "$status" -ne 0 ]
    [[ "$stderr" == *"'server.mse.persistence.enabled' cannot be enabled when 'server.kind' is 'Deployment'"* ]]
}

@test "Deployment/agent: test initContainer image and tag" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=Deployment' \
        --set 'server.agent.enabled=true' \
        --set 'global.initContainer.image=ubuntu' \
        --set 'global.initContainer.tag=24.04' \
        --namespace default \
        --show-only templates/deployment.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.initContainers[]? | select(.name == "init-agent") | .image' | tee -a /dev/stderr)

    [ "${actual}" == "ubuntu:24.04" ]
}

@test "Deployment/agent: baseUrl with a double quote and a colon-space renders valid YAML and round-trips" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=Deployment' \
        --set 'server.agent.enabled=true' \
        --set-json 'server.baseUrl="http://example.com/\"a\": b\\n"' \
        --namespace default \
        --show-only templates/deployment.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.spec.template.spec.containers[] | select(.name == "varnish-enterprise-agent") | .env[] | select(.name == "VARNISH_CONTROLLER_BASE_URL") | .value' | tee -a /dev/stderr)

    [ "${actual}" == 'http://example.com/"a": b\n' ]
}

@test "Deployment/agent: baseUrl is derived from the Pod IP and server.http.port" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    for case in '6081=http://$(VARNISH_CONTROLLER_VARNISH_HOST):6081' \
                '80=http://$(VARNISH_CONTROLLER_VARNISH_HOST)' \
                '"8080"=http://$(VARNISH_CONTROLLER_VARNISH_HOST):8080'; do
        local actual=$((helm template \
            --set 'server.kind=Deployment' \
            --set 'server.agent.enabled=true' \
            --set-json "server.http.port=${case%%=*}" \
            --namespace default \
            --show-only templates/deployment.yaml \
            . || render_failed) | tee -a /dev/stderr |
            yq -r '.spec.template.spec.containers[] | select(.name == "varnish-enterprise-agent") | .env[] | select(.name == "VARNISH_CONTROLLER_BASE_URL") | .value' | tee -a /dev/stderr)
        [ "${actual}" == "${case#*=}" ]
    done
}

@test "Deployment/agent/persistence: cannot be enabled" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=Deployment" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.persistence.enabled=true' \
        --namespace default \
        --show-only templates/deployment.yaml \
        . || true) 2>&1 |
        tee -a /dev/stderr)

    [[ "${actual}" == *"'server.agent.persistence.enabled' cannot be enabled"* ]]
}

@test "Deployment/agent/persistence: can be enabled with volume name" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=Deployment" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.persistence.enableWithVolumeName=my-varnish-controller-volume' \
        --namespace default \
        --show-only templates/deployment.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .volumeMounts[]? | select(.name == "my-varnish-controller-volume")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"my-varnish-controller-volume","mountPath":"/var/lib/varnish-controller"}' ]
}

@test "Deployment/extraVolumeClaimTemplates: cannot be enabled" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=Deployment' \
        --set "server.extraVolumeClaimTemplates[0].metadata.name=hello-pv" \
        --set "server.extraVolumeClaimTemplates[0].spec.accessModes[0]=ReadWriteOnce" \
        --set "server.extraVolumeClaimTemplates[0].spec.resources.requests.storage=10Gi" \
        --namespace default \
        --show-only templates/deployment.yaml \
        . || true) 2>&1 |
        tee -a /dev/stderr)

    [[ "${actual}" == *"'server.extraVolumeClaimTemplates' cannot be enabled"* ]]
}
