#!/usr/bin/env bats

load _helpers

@test "test hook: rendered with the test annotation" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    local object=$((helm template \
        --namespace default \
        --show-only templates/tests/test-connection.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" | yq -r '.kind')
    [ "${actual}" == "Pod" ]

    local actual=$(echo "$object" | yq -r '.metadata.name')
    [ "${actual}" == "release-name-${fn}-test-connection" ]

    local actual=$(echo "$object" | yq -r '.metadata.annotations["helm.sh/hook"]')
    [ "${actual}" == "test" ]

    local actual=$(echo "$object" | yq -r '.metadata.annotations["helm.sh/hook-delete-policy"]')
    [ "${actual}" == "before-hook-creation,hook-succeeded" ]

    local actual=$(echo "$object" | yq -r '.spec.restartPolicy')
    [ "${actual}" == "Never" ]
}

@test "test hook: not rendered without a Service" {
    cd "$(chart_dir)"

    run --separate-stderr helm template \
        --set 'server.service.enabled=false' \
        --namespace default \
        --show-only templates/tests/test-connection.yaml \
        .
    [ "$status" -ne 0 ]
    [[ "$stderr" == *"could not find template"* ]]
}

@test "test hook: not rendered without an HTTP or HTTPS port" {
    cd "$(chart_dir)"

    run --separate-stderr helm template \
        --set 'server.service.http.enabled=false' \
        --set 'server.service.extraServices[0].name=x' \
        --set 'server.service.extraServices[0].port=1' \
        --set 'server.service.extraServices[0].targetPort=1' \
        --namespace default \
        --show-only templates/tests/test-connection.yaml \
        .
    [ "$status" -ne 0 ]
    [[ "$stderr" == *"could not find template"* ]]
}

@test "test hook: requests the Service HTTP port" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    local object=$((helm template \
        --set 'server.service.http.port=8080' \
        --namespace default \
        --show-only templates/tests/test-connection.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" | yq -r '.spec.containers[0].command[-1]')
    [ "${actual}" == "http://release-name-${fn}:8080/" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.containers[0].command | contains(["--insecure"])')
    [ "${actual}" == "false" ]
}

@test "test hook: the URL is an argument of the script, not part of it" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --namespace default \
        --show-only templates/tests/test-connection.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" | yq -r -o=json -I=0 '.spec.containers[0].command[0:2]')
    [ "${actual}" == '["sh","-c"]' ]

    local actual=$(echo "$object" | yq -r '.spec.containers[0].command[2]')
    [[ "${actual}" == *'curl '*'"$@"'* ]]
    [[ "${actual}" != *"release-name"* ]]

    # $0 of the script, then its arguments
    local actual=$(echo "$object" | yq -r '.spec.containers[0].command[3]')
    [ "${actual}" == "sh" ]
}

@test "test hook: uses https without verification when TLS is the only port" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    local object=$((helm template \
        --set 'server.http.enabled=false' \
        --set 'server.tls.enabled=true' \
        --namespace default \
        --show-only templates/tests/test-connection.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" | yq -r '.spec.containers[0].command[-2]')
    [ "${actual}" == "--insecure" ]

    local actual=$(echo "$object" | yq -r '.spec.containers[0].command[-1]')
    [ "${actual}" == "https://release-name-${fn}:443/" ]
}

@test "test hook: headless Service uses the listener port" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    local actual=$((helm template \
        --set 'server.service.type=ClusterIP' \
        --set 'server.service.clusterIP=None' \
        --namespace default \
        --show-only templates/tests/test-connection.yaml \
        . || render_failed) |
        yq -r '.spec.containers[0].command[-1]' |
        tee -a /dev/stderr)
    [ "${actual}" == "http://release-name-${fn}:6081/" ]
}

@test "test hook: has no selector label" {
    cd "$(chart_dir)"

    # With them, the Service, the PodDisruptionBudget, the NetworkPolicy and
    # the workload would take the test Pod for a Varnish Pod.
    local actual=$((helm template \
        --namespace default \
        --show-only templates/tests/test-connection.yaml \
        . || render_failed) |
        yq -r -o=json -I=0 '.metadata.labels | keys | sort' |
        tee -a /dev/stderr)
    [ "${actual}" == '["app.kubernetes.io/component","app.kubernetes.io/managed-by","helm.sh/chart"]' ]
}

@test "test hook: inherits image, securityContext, imagePullSecrets and resources" {
    cd "$(chart_dir)"

    local flags=(
        --set 'global.imagePullSecrets[0].name=ps'
        --set 'server.resources.limits.memory=1Gi'
        --set 'server.securityContext.readOnlyRootFilesystem=true'
        --namespace default
    )
    local object=$((helm template "${flags[@]}" \
        --show-only templates/tests/test-connection.yaml \
        . || render_failed) |
        tee -a /dev/stderr)
    local expected=$((helm template "${flags[@]}" \
        --show-only templates/deployment.yaml \
        . || render_failed) |
        yq -r '.spec.template.spec.containers[0].image' |
        tee -a /dev/stderr)

    local actual=$(echo "$object" | yq -r '.spec.containers[0].image')
    [ -n "${expected}" ]
    [ "${actual}" == "${expected}" ]

    local actual=$(echo "$object" | yq -r -o=json -I=0 '.spec.imagePullSecrets')
    [ "${actual}" == '[{"name":"ps"}]' ]

    local actual=$(echo "$object" | yq -r '.spec.containers[0].resources.limits.memory')
    [ "${actual}" == "1Gi" ]

    local actual=$(echo "$object" | yq -r '.spec.containers[0].securityContext.runAsNonRoot')
    [ "${actual}" == "true" ]

    local actual=$(echo "$object" | yq -r '.spec.containers[0].securityContext.readOnlyRootFilesystem')
    [ "${actual}" == "true" ]

    local expected=$(yq -r '.global.podSecurityContext.fsGroup' values.yaml)
    local actual=$(echo "$object" | yq -r '.spec.securityContext.fsGroup')
    [ "${actual}" == "${expected}" ]
}

@test "test hook: inherits nodeSelector and tolerations" {
    cd "$(chart_dir)"

    # Without them the Pod cannot start where the nodes that run Varnish are
    # tainted or labelled, and "helm test" waits until it times out.
    local flags=(
        --set 'server.nodeSelector.pool=cache'
        --set 'server.tolerations[0].key=dedicated'
        --set 'server.tolerations[0].operator=Exists'
        --namespace default
    )
    local object=$((helm template "${flags[@]}" \
        --show-only templates/tests/test-connection.yaml \
        . || render_failed) |
        tee -a /dev/stderr)
    local workload=$((helm template "${flags[@]}" \
        --show-only templates/deployment.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local expected=$(echo "$workload" | yq -r -o=json -I=0 '.spec.template.spec.nodeSelector')
    local actual=$(echo "$object" | yq -r -o=json -I=0 '.spec.nodeSelector')
    [ "${expected}" == '{"pool":"cache"}' ]
    [ "${actual}" == "${expected}" ]

    local expected=$(echo "$workload" | yq -r -o=json -I=0 '.spec.template.spec.tolerations')
    local actual=$(echo "$object" | yq -r -o=json -I=0 '.spec.tolerations')
    [ "${expected}" == '[{"key":"dedicated","operator":"Exists"}]' ]
    [ "${actual}" == "${expected}" ]
}

@test "test hook: inherits nodeSelector and tolerations given as template strings" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set-string 'server.nodeSelector=pool: {{ .Release.Name }}' \
        --set-string 'server.tolerations=- key: {{ .Release.Name }}' \
        --namespace default \
        --show-only templates/tests/test-connection.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" | yq -r -o=json -I=0 '.spec.nodeSelector')
    [ "${actual}" == '{"pool":"release-name"}' ]

    local actual=$(echo "$object" | yq -r -o=json -I=0 '.spec.tolerations')
    [ "${actual}" == '[{"key":"release-name"}]' ]
}

@test "test hook: no nodeSelector or tolerations with default values" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --namespace default \
        --show-only templates/tests/test-connection.yaml \
        . || render_failed) |
        yq -r -o=json -I=0 '[.spec.nodeSelector, .spec.tolerations]' |
        tee -a /dev/stderr)
    [ "${actual}" == '[null,null]' ]
}

@test "test hook: keeps trying for about a minute" {
    cd "$(chart_dir)"

    # "helm install" returns before the Pods are ready: the Service refuses
    # connections until then, and a refused connection fails at once.
    local actual=$((helm template \
        --namespace default \
        --show-only templates/tests/test-connection.yaml \
        . || render_failed) |
        yq -r '.spec.containers[0].command[2]' |
        tee -a /dev/stderr)
    [ -n "${actual}" ]

    # Run it with a clock that only moves when curl or sleep wait, and a curl
    # that always times out: it gives up after 60 seconds, without a request
    # that outlasts them.
    local bin="${BATS_TEST_TMPDIR}/bin"
    mkdir -p "${bin}"
    echo 1000 >"${BATS_TEST_TMPDIR}/clock"
    cat >"${bin}/date" <<'STUB'
#!/bin/sh
cat "$CLOCK"
STUB
    cat >"${bin}/sleep" <<'STUB'
#!/bin/sh
echo $(($(cat "$CLOCK") + $1)) >"$CLOCK"
STUB
    cat >"${bin}/curl" <<'STUB'
#!/bin/sh
while [ "$1" != --max-time ]; do shift; done
echo "$2" >>"$CALLS"
echo $(($(cat "$CLOCK") + $2)) >"$CLOCK"
exit 28
STUB
    chmod +x "${bin}"/*

    local status=0
    CLOCK="${BATS_TEST_TMPDIR}/clock" CALLS="${BATS_TEST_TMPDIR}/calls" PATH="${bin}:${PATH}" \
        sh -c "${actual}" sh http://varnish/ || status=$?
    [ "${status}" -eq 1 ]

    # 1000 + 60: the last request ends at the deadline, then one sleep.
    local clock=$(cat "${BATS_TEST_TMPDIR}/clock")
    [ "${clock}" -le 1062 ]
    [ "${clock}" -ge 1060 ]
    local calls=$(tr '\n' ' ' <"${BATS_TEST_TMPDIR}/calls")
    echo "max-time: ${calls}" >&2
    [ "${calls}" == "5 5 5 5 5 5 5 5 4 " ]
}

@test "test hook: uses the service account of the Varnish Pods, without its token" {
    cd "$(chart_dir)"

    # An existing account can be what carries the image pull secrets.
    local flags=(
        --set 'serviceAccount.create=false'
        --set 'serviceAccount.name=puller'
        --namespace default
    )
    local object=$((helm template "${flags[@]}" \
        --show-only templates/tests/test-connection.yaml \
        . || render_failed) |
        tee -a /dev/stderr)
    local workload=$((helm template "${flags[@]}" \
        --show-only templates/deployment.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local expected=$(echo "$workload" | yq -r '.spec.template.spec.serviceAccountName')
    local actual=$(echo "$object" | yq -r '.spec.serviceAccountName')
    [ "${expected}" == "puller" ]
    [ "${actual}" == "${expected}" ]

    local actual=$(echo "$object" | yq -r '.spec.automountServiceAccountToken')
    [ "${actual}" == "false" ]
}

@test "test hook: runs next to a Varnish Pod when the Service only routes to the node" {
    cd "$(chart_dir)"

    local object=$((helm template rel . \
        --set 'server.service.internalTrafficPolicy=Local' \
        --namespace default \
        --show-only templates/tests/test-connection.yaml \
        || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.affinity.podAffinity.requiredDuringSchedulingIgnoredDuringExecution')
    [ "${actual}" == '[{"topologyKey":"kubernetes.io/hostname","labelSelector":{"matchLabels":{"app.kubernetes.io/name":"'"$(chart_name)"'","app.kubernetes.io/instance":"rel"}}}]' ]

    local policy
    for policy in "" Cluster; do
        local object=$((helm template rel . \
            --set "server.service.internalTrafficPolicy=${policy}" \
            --namespace default \
            --show-only templates/tests/test-connection.yaml \
            || render_failed) |
            tee -a /dev/stderr)

        local actual=$(echo "$object" | yq -r -o=json -I=0 '.spec.affinity')
        [ "${actual}" == "null" ]
    done
}

@test "test hook: headless Service without a type uses the listener port" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    # Kubernetes makes a Service without a type a ClusterIP.
    for type in null ''; do
        local actual=$((helm template \
            --set "server.service.type=${type}" \
            --set 'server.service.clusterIP=None' \
            --namespace default \
            --show-only templates/tests/test-connection.yaml \
            . || render_failed) |
            yq -r '.spec.containers[0].command[-1]' |
            tee -a /dev/stderr)
        [ "${actual}" == "http://release-name-${fn}:6081/" ]
    done
}
