#!/usr/bin/env bats

load _helpers

@test "Validate/server.kind: fails on invalid value" {
    cd "$(chart_dir)"

    run --separate-stderr helm template \
        --set 'server.kind=Foo' \
        --namespace default \
        .

    [ "$status" -ne 0 ]
    [[ "${stderr}" == *"'server.kind' must be one of Deployment, StatefulSet, DaemonSet, got 'Foo'"* ]]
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

@test "Validate/kubeVersion: fails below Kubernetes 1.23" {
    cd "$(chart_dir)"

    run --separate-stderr helm template \
        --kube-version 1.22.0 \
        --namespace default \
        .

    [ "$status" -ne 0 ]
    [[ "${stderr}" == *"chart requires kubeVersion: >=1.23.0-0 which is incompatible with Kubernetes v1.22.0"* ]]
}

@test "Validate/kubeVersion: accepts 1.23 and provider builds" {
    cd "$(chart_dir)"

    for version in 1.23.0 v1.23.0-gke.100 v1.29.3-gke.100 v1.30.2-eks-1552ad0 v1.31.4+k3s1; do
        helm template \
            --kube-version "${version}" \
            --namespace default \
            . > /dev/null
    done
}
