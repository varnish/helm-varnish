#!/usr/bin/env bats

load _helpers

@test "Service: headless TLS service uses server TLS port instead of non-existent server.service.tls.port (non-regression test)" {
    cd "$(chart_dir)"
    local actual=$((helm template \
        --set 'server.service.type=ClusterIP' \
        --set 'server.service.clusterIP=None' \
        --set 'server.service.https.enabled=true' \
        --set 'server.tls.enabled=true' \
        --set 'server.tls.port=443' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.spec.ports[1].port' | tee -a /dev/stderr)
    [ "${actual}" = "443" ]
}

@test "Service/externalTrafficPolicy: defaults to Cluster for a NodePort Service" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.service.type=NodePort' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.externalTrafficPolicy' |
        tee -a /dev/stderr)

    [ "${actual}" == "Cluster" ]
}

@test "Service/externalTrafficPolicy: can be changed by user, for example Local" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.service.type=LoadBalancer' \
        --set 'server.service.externalTrafficPolicy=Local' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.externalTrafficPolicy' |
        tee -a /dev/stderr)

    [ "${actual}" == "Local" ]
}

@test "Service/externalTrafficPolicy: not rendered for a ClusterIP Service" {
    cd "$(chart_dir)"

    # Kubernetes rejects the field on a Service that is not NodePort or
    # LoadBalancer, the default values included.
    local actual=$((helm template \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.spec | has("externalTrafficPolicy")')
    [ "${actual}" == "false" ]

    local actual=$((helm template \
        --set 'server.service.type=ClusterIP' \
        --set 'server.service.clusterIP=None' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.spec | has("externalTrafficPolicy")')
    [ "${actual}" == "false" ]

    local actual=$((helm template \
        --set 'server.service.type=null' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.spec | has("externalTrafficPolicy")')
    [ "${actual}" == "false" ]
}

@test "Service/type: defaults to ClusterIP" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" | yq -r '.spec.type')
    [ "${actual}" == "ClusterIP" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '[.spec.ports[] | has("nodePort")] | any')
    [ "${actual}" == "false" ]
}

@test "Service/type: NodePort with nodePort still renders" {
    cd "$(chart_dir)"
    local port=$(yq -r '.server.http.port' < values.yaml)

    local object=$((helm template \
        --set 'server.service.type=NodePort' \
        --set 'server.service.http.nodePort=30080' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" | yq -r '.spec.type')
    [ "${actual}" == "NodePort" ]

    local actual=$(echo "$object" | yq -r '.spec.externalTrafficPolicy')
    [ "${actual}" == "Cluster" ]

    local actual=$(echo "$object" | yq -r -o=json -I=0 '.spec.ports' |
        tee -a /dev/stderr)
    [ "${actual}" == "[{\"name\":\"http\",\"port\":80,\"targetPort\":${port},\"nodePort\":30080}]" ]
}

@test "Service/nodePort: ignored with the default type" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.service.http.nodePort=30080' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.spec.ports[0] | has("nodePort")')
    [ "${actual}" == "false" ]
}

@test "Service/internalTrafficPolicy: follows the values default" {
    cd "$(chart_dir)"
    local expected=$(yq -r '.server.service.internalTrafficPolicy' < values.yaml)

    local object=$((helm template \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.internalTrafficPolicy // ""' |
        tee -a /dev/stderr)

    [ "${actual}" == "${expected}" ]
}

@test "Service/internalTrafficPolicy: can be changed by user, for example Local" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.service.internalTrafficPolicy=Local' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.internalTrafficPolicy' |
        tee -a /dev/stderr)

    [ "${actual}" == "Local" ]
}

@test "Service: no http port when server.http.enabled is false" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.http.enabled=false' \
        --set 'server.tls.enabled=true' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.ports | map(.name)' | tee -a /dev/stderr)

    [ "${actual}" == '["https"]' ]
}

@test "Service: https port not exposed by server.tls.enabled alone" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.tls.enabled=true' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.ports | map(.name)' | tee -a /dev/stderr)

    [ "${actual}" == '["http"]' ]
}

@test "Service: server.service.http.enabled=false still hides the http port" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.service.http.enabled=false' \
        --set 'server.tls.enabled=true' \
        --set 'server.service.https.enabled=true' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.ports | map(.name)' | tee -a /dev/stderr)

    [ "${actual}" == '["https"]' ]
}

@test "Service: no https port when server.tls.enabled is false" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.service.https.enabled=true' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.ports | map(.name)' | tee -a /dev/stderr)

    [ "${actual}" == '["http"]' ]
}

@test "Service: fails with no listener" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.http.enabled=false' \
        --namespace default \
        --show-only templates/service.yaml \
        . || true) 2>&1 |
        tee -a /dev/stderr)

    [[ "${actual}" == *"The Service has no port"* ]]
}

@test "Service: extraServices alone render without a listener" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.http.enabled=false' \
        --set 'server.livenessProbe=' \
        --set 'server.readinessProbe=' \
        --set 'server.service.extraServices[0].name=proxy' \
        --set 'server.service.extraServices[0].targetPort=8088' \
        --set 'server.service.extraServices[0].port=8088' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.ports | map(.name)' | tee -a /dev/stderr)

    [ "${actual}" == '["extra-proxy"]' ]
}

@test "Service: tls-only headless uses server.tls.port" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.service.type=ClusterIP' \
        --set 'server.service.clusterIP=None' \
        --set 'server.http.enabled=false' \
        --set 'server.tls.enabled=true' \
        --set 'server.tls.port=8443' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.ports' | tee -a /dev/stderr)

    [ "${actual}" == '[{"name":"https","port":8443,"targetPort":8443}]' ]
}

@test "Service/annotations: server and global Pod annotations do not leak into the Service" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'global.podAnnotations.scrape=yes' \
        --set 'server.podAnnotations.owner=me' \
        --set 'server.annotations.note=a' \
        --set 'server.service.annotations.svc=one' \
        --namespace default \
        --show-only templates/service.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 'select(document_index == 0) | .metadata.annotations' |
        tee -a /dev/stderr)

    [ "${actual}" == '{"svc":"one"}' ]
}

@test "Service: headless without a type uses the listener port" {
    cd "$(chart_dir)"

    # Kubernetes makes a Service without a type a ClusterIP.
    for type in null ''; do
        local object=$((helm template \
            --set "server.service.type=${type}" \
            --set 'server.service.clusterIP=None' \
            --namespace default \
            --show-only templates/service.yaml \
            . || render_failed) |
            tee -a /dev/stderr)
        local actual=$(echo "$object" | yq -r '.spec.ports[0].port')
        [ "${actual}" = "6081" ]
        actual=$(echo "$object" | yq -r '.spec.type')
        [ "${actual}" = "null" ]
    done
}
