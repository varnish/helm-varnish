#!/usr/bin/env bats

load _helpers

@test "Validate/server.kind: fails on invalid value" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=Foo' \
        --namespace default \
        . || echo "---") 2>&1 |
        tee -a /dev/stderr)

    [[ "${actual}" == *"'server.kind' must be one of Deployment, StatefulSet, DaemonSet, got 'Foo'"* ]]
}

@test "Validate/server.kind: accepts valid values" {
    cd "$(chart_dir)"

    for kind in Deployment StatefulSet DaemonSet; do
        helm template \
            --set "server.kind=${kind}" \
            --namespace default \
            . > /dev/null
    done
}
