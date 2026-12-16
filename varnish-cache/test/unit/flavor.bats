#!/usr/bin/env bats

load _helpers

# The Varnish Cache chart shares its templates with the Varnish Enterprise
# chart. These check that no Enterprise-only feature leaks into it.
ENTERPRISE_ONLY='mse|license|cluster[-_.]|activedns|varnish-controller|agent-credentials'

@test "Flavor: Cache chart is flagged as cache" {
    cd "$(chart_dir)"
    local actual=$(yq -r '.annotations.flavor' Chart.yaml)
    [ "${actual}" == "cache" ]
}

@test "Flavor: does not render Enterprise-only resources and arguments" {
    cd "$(chart_dir)"

    for kind in Deployment StatefulSet DaemonSet; do
        local object
        object=$(helm template \
            --set "server.kind=${kind}" \
            --namespace default \
            . 2>/dev/null)
        echo "$object" >&2

        local matches=$(echo "$object" | grep -iE "${ENTERPRISE_ONLY}" || true)
        [ -z "${matches}" ]

        # No storage (-s) argument, Varnish Cache uses its default storage
        local actual=$(echo "$object" |
            yq -r -o=json -I=0 "select(.kind == \"${kind}\") | .spec.template.spec.containers[0].command | contains([\"-s\"])" |
            tee -a /dev/stderr)
        [ "${actual}" == "false" ]
    done
}

@test "Flavor: only the secret init container, no agent secret variable" {
    cd "$(chart_dir)"

    for kind in Deployment StatefulSet DaemonSet; do
        local object
        object=$(helm template \
            --set "server.kind=${kind}" \
            --namespace default \
            . 2>/dev/null)
        echo "$object" >&2

        local actual=$(echo "$object" |
            yq -r -o=json -I=0 "select(.kind == \"${kind}\") | .spec.template.spec.initContainers | map(.name)" |
            tee -a /dev/stderr)
        [ "${actual}" == '["varnish-cache-secret"]' ]

        local matches=$(echo "$object" | grep VARNISH_CONTROLLER_VARNISH_SECRET || true)
        [ -z "${matches}" ]
    done
}

@test "Flavor: no Varnish Controller agent variables" {
    cd "$(chart_dir)"

    # The agent name depends on the kind and on autoscaling in Varnish Enterprise
    for flags in \
        'server.kind=Deployment' \
        'server.kind=StatefulSet' \
        'server.kind=DaemonSet' \
        'server.kind=Deployment,server.autoscaling.enabled=true,server.autoscaling.maxReplicas=5' \
        'server.kind=StatefulSet,server.autoscaling.enabled=true,server.autoscaling.maxReplicas=5'; do
        local object
        object=$(helm template \
            --set "${flags}" \
            --namespace default \
            . 2>/dev/null)
        echo "$object" >&2

        local matches=$(echo "$object" | grep VARNISH_CONTROLLER_ || true)
        [ -z "${matches}" ]
    done
}

@test "Flavor: no agent credentials Secret" {
    cd "$(chart_dir)"

    for kind in Deployment StatefulSet DaemonSet; do
        local actual=$( (helm template \
            --set "server.kind=${kind}" \
            --namespace default \
            . || render_failed) |
            yq -r 'select(.kind == "Secret") | .metadata.name' |
            tee -a /dev/stderr)
        [ "${actual}" == "" ]
    done
}

@test "Flavor: rejects Enterprise-only values" {
    cd "$(chart_dir)"

    for value in \
        'cluster.enabled=true' \
        'server.mse.enabled=true' \
        'server.mse4.enabled=true' \
        'server.agent.enabled=true' \
        'server.agent.privateToken=token' \
        'server.agent.privateTokenFrom.name=my-secret' \
        'server.initAgent.enabled=true' \
        'server.licenseSecret=license' \
        'server.baseUrl=http://example.com'; do
        run helm template --set "${value}" --namespace default .
        [ "$status" -ne 0 ]
        [[ "$output" == *"want null"* || "$output" == *"Expected: null"* ]]
    done
}

@test "Flavor: accepts null Enterprise-only values" {
    cd "$(chart_dir)"

    for value in \
        'cluster=null' \
        'server.mse=null' \
        'server.mse4=null' \
        'server.agent=null' \
        'server.initAgent=null' \
        'server.licenseSecret=null' \
        'server.baseUrl=null'; do
        run helm template --set "${value}" --namespace default .
        [ "$status" -eq 0 ]
    done
}

@test "Flavor: shutdown_delay delayed shutdown is rejected" {
    cd "$(chart_dir)"

    run helm template \
        --set 'server.delayedShutdown.method=shutdown_delay' \
        --namespace default \
        .
    [ "$status" -ne 0 ]
    [[ "$output" == *"'shutdown_delay' requires Varnish Enterprise"* ]]
}

@test "Flavor: no vcli container, terminationGracePeriodSeconds unchanged" {
    cd "$(chart_dir)"

    for kind in Deployment StatefulSet DaemonSet; do
        local object=$((helm template \
            --set "server.kind=${kind}" \
            --set 'server.terminationGracePeriodSeconds=90' \
            --namespace default \
            . || render_failed) |
            tee -a /dev/stderr)

        if echo "$object" | grep -qi vcli; then false; fi

        local actual=$(echo "$object" |
            yq -r 'select(.kind == "'"${kind}"'") | .spec.template.spec.terminationGracePeriodSeconds')
        [ "${actual}" == "90" ]
    done
}

@test "Flavor: chart metadata has home, sources and icon" {
    cd "$(chart_dir)"

    local actual=$(yq -r '.home' Chart.yaml | tee -a /dev/stderr)
    [ "${actual}" == "https://varnish-cache.org" ]

    local actual=$(yq -r '.sources[0]' Chart.yaml | tee -a /dev/stderr)
    [ "${actual}" == "https://github.com/varnish/helm-varnish" ]

    local actual=$(yq -r '.icon' Chart.yaml | tee -a /dev/stderr)
    [[ "${actual}" == https://docs.varnish-software.com/* ]]

    # varnish.com is not a Varnish Software domain
    for field in '.home' '.sources[]' '.icon'; do
        local actual=$(yq -r "${field}" Chart.yaml | tee -a /dev/stderr)
        [[ "${actual}" != *varnish.com* ]]
    done
}

@test "Flavor: test hook uses the Varnish Cache image" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --namespace default \
        --show-only templates/tests/test-connection.yaml \
        . || render_failed) |
        yq -r '.spec.containers[0].image' |
        tee -a /dev/stderr)
    [ "${actual}" == "docker.io/varnish:$(app_version)" ]
}
