#!/usr/bin/env bats

load _helpers

chart=$(chart_name)

@test "StatefulSet: disabled by default" {
    cd "$(chart_dir)"
    run --separate-stderr helm template \
        --namespace default \
        --show-only templates/statefulset.yaml \
        .
    [ "$status" -ne 0 ]
    [[ "$stderr" == *"could not find template"* ]]
}

@test "StatefulSet: can be enabled" {
    cd "$(chart_dir)"
    local actual=$((helm template \
        --set 'server.kind=StatefulSet' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r 'length > 0' | tee -a /dev/stderr)
    [ "${actual}" = "true" ]
}

@test "StatefulSet/strategy: cannot be enabled" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.strategy.type=RollingUpdate' \
        --set 'server.strategy.rollingUpdate.maxUnavailable=1' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || true) 2>&1 |
        tee -a /dev/stderr)

    [[ "${actual}" == *"'server.strategy' cannot be enabled"* ]]
}

@test "StatefulSet/updateStrategy: can be disabled" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.updateStrategy=' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.updateStrategy' | tee -a /dev/stderr)

    [ "${actual}" == "null" ]
}

@test "StatefulSet/updateStrategy: can be configured" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.updateStrategy.type=RollingUpdate' \
        --set 'server.updateStrategy.rollingUpdate.maxUnavailable=1' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.updateStrategy' | tee -a /dev/stderr)

    [ "${actual}" == '{"rollingUpdate":{"maxUnavailable":1},"type":"RollingUpdate"}' ]
}

@test "StatefulSet/updateStrategy: can be configured as templated string" {
    cd "$(chart_dir)"

    local updateStrategy='
type: RollingUpdate
rollingUpdate:
  maxUnavailable: {{ 1 }}
'

    local actual=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set "server.updateStrategy=$updateStrategy" \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.updateStrategy' | tee -a /dev/stderr)

    [ "${actual}" == '{"type":"RollingUpdate","rollingUpdate":{"maxUnavailable":1}}' ]
}

@test "StatefulSet/mse/persistence: disabled by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.volumeClaimTemplates[]? | select(.metadata.name == "release-name-mse")' |
            tee -a /dev/stderr)
    [ "${actual}" = "" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-mse")' |
            tee -a /dev/stderr)
    [ "${actual}" = "" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .volumeMounts[] | select(.name == "release-name-mse")' |
            tee -a /dev/stderr)
    [ "${actual}" = "" ]
}

@test "StatefulSet/mse/persistence: can be enabled" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse.persistence.enabled=true' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.volumeClaimTemplates[]? | select(.metadata.name == "release-name-mse") |
            .spec' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"accessModes":["ReadWriteOnce"],"resources":{"requests":{"storage":"10Gi"}}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-mse")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-mse","configMap":{"name":"release-name-'"${chart}"'-mse"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .volumeMounts[] | select(.name == "release-name-mse")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-mse","mountPath":"/var/lib/mse"}' ]
}

@test "StatefulSet/mse/persistence: initContainer is not defined by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse-config") |
              .name'  | tee -a /dev/stderr)
    [ "${actual}" = '' ]
}

@test "StatefulSet/mse/persistence: initContainer is defined when persistence is configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse.enabled=true' \
        --set 'server.mse.persistence.enabled=true' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse-config") |
              .name'  | tee -a /dev/stderr)
    [ "${actual}" = 'mse-config' ]
}

@test "StatefulSet/mse/persistence: initContainer is not defined when mse is disabled" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse4.enabled=true' \
        --set 'server.mse.persistence.enabled=true' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse-config") |
              .name'  | tee -a /dev/stderr)
    [ "${actual}" = '' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.volumeClaimTemplates[]? | select(.metadata.name == "release-name-mse") | .metadata.name' |
            tee -a /dev/stderr)
    [ "${actual}" = '' ]
}

@test "StatefulSet/mse/persistence: mse-config inherits global.securityContext and global.resources" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse.enabled=true' \
        --set 'server.mse.persistence.enabled=true' \
        --set 'global.securityContext.allowPrivilegeEscalation=false' \
        --set 'global.securityContext.capabilities.drop[0]=ALL' \
        --set 'global.securityContext.seccompProfile.type=RuntimeDefault' \
        --set 'global.resources.limits.cpu=100m' \
        --set 'global.resources.requests.cpu=100m' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse-config") |
              .securityContext' | tee -a /dev/stderr)
    [ "${actual}" = '{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"runAsNonRoot":true,"runAsUser":999,"seccompProfile":{"type":"RuntimeDefault"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse-config") |
              .resources' | tee -a /dev/stderr)
    [ "${actual}" = '{"limits":{"cpu":"100m"},"requests":{"cpu":"100m"}}' ]

    # No init container is left without the settings Pod Security "restricted" asks for
    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            [.spec.template.spec.initContainers[] | select(
                .securityContext.allowPrivilegeEscalation != false or
                (.securityContext.capabilities.drop | @json) != "[\"ALL\"]" or
                .securityContext.runAsNonRoot != true or
                .securityContext.seccompProfile.type != "RuntimeDefault") |
              .name]' | tee -a /dev/stderr)
    [ "${actual}" = '[]' ]
}

@test "StatefulSet/mse/persistence: server.securityContext overrides global for mse-config" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse.enabled=true' \
        --set 'server.mse.persistence.enabled=true' \
        --set 'global.securityContext.hello=world' \
        --set 'server.securityContext.runAsUser=1000' \
        --set 'global.resources.limits.cpu=100m' \
        --set 'global.resources.requests.cpu=100m' \
        --set 'server.resources.limits.cpu=500m' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse-config") |
              .securityContext' | tee -a /dev/stderr)
    [ "${actual}" = '{"hello":"world","runAsNonRoot":true,"runAsUser":1000}' ]

    local server=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[] | select(.name == "'"$chart"'") |
              .securityContext' | tee -a /dev/stderr)
    [ "${actual}" = "${server}" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse-config") |
              .resources' | tee -a /dev/stderr)
    [ "${actual}" = '{"limits":{"cpu":"500m"},"requests":{"cpu":"100m"}}' ]

    local server=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[] | select(.name == "'"$chart"'") |
              .resources' | tee -a /dev/stderr)
    [ "${actual}" = "${server}" ]
}

@test "StatefulSet/mse/persistence: mse-config has no resources by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse.enabled=true' \
        --set 'server.mse.persistence.enabled=true' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse-config") |
              .resources' | tee -a /dev/stderr)
    [ "${actual}" = 'null' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse-config") |
              .securityContext' | tee -a /dev/stderr)
    [ "${actual}" = '{"runAsNonRoot":true,"runAsUser":999}' ]
}

@test "StatefulSet/mse/persistence: can be enabled with custom values" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse.persistence.enabled=true' \
        --set 'server.mse.persistence.mountPath=/data1/mse' \
        --set 'server.mse.persistence.storageSize=100G' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.volumeClaimTemplates[]? | select(.metadata.name == "release-name-mse") |
            .spec' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"accessModes":["ReadWriteOnce"],"resources":{"requests":{"storage":"100G"}}}' ]

    local containerObject=$(echo "$object" |
        yq -r '.spec.template.spec.containers[] | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$containerObject" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-mse")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-mse","mountPath":"/data1/mse"}' ]
}

@test "StatefulSet/mse4/persistence: disabled by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse4.enabled=true' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.volumeClaimTemplates[]? | select(.metadata.name == "release-name-mse4")' |
            tee -a /dev/stderr)
    [ "${actual}" = "" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-mse4")' |
            tee -a /dev/stderr)
    [ "${actual}" = "" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .volumeMounts[] | select(.name == "release-name-mse4")' |
            tee -a /dev/stderr)
    [ "${actual}" = "" ]
}

@test "StatefulSet/mse4/persistence: can be enabled" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse4.enabled=true' \
        --set 'server.mse4.persistence.enabled=true' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.volumeClaimTemplates[]? | select(.metadata.name == "release-name-mse4") |
            .spec' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"accessModes":["ReadWriteOnce"],"resources":{"requests":{"storage":"10Gi"}}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-mse4")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-mse4","configMap":{"name":"release-name-'"${chart}"'-mse4"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .volumeMounts[] | select(.name == "release-name-mse4")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-mse4","mountPath":"/var/lib/mse4"}' ]
}

@test "StatefulSet/mse4/persistence: initContainer is not defined by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse4.enabled=true' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse4-config") |
              .name'  | tee -a /dev/stderr)
    [ "${actual}" = '' ]
}

@test "StatefulSet/mse4/persistence: initContainer is defined when persistence is configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse4.enabled=true' \
        --set 'server.mse4.persistence.enabled=true' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse4-config") |
              .name'  | tee -a /dev/stderr)
    [ "${actual}" = 'mse4-config' ]
}

@test "StatefulSet/mse4/persistence: initContainer is not defined when mse4 is disabled" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse4.persistence.enabled=true' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse4-config") |
              .name'  | tee -a /dev/stderr)
    [ "${actual}" = '' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.volumeClaimTemplates[]? | select(.metadata.name == "release-name-mse4") | .metadata.name' |
            tee -a /dev/stderr)
    [ "${actual}" = '' ]
}

@test "StatefulSet/mse4/persistence: mse4-config inherits global.securityContext and global.resources" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse4.enabled=true' \
        --set 'server.mse4.persistence.enabled=true' \
        --set 'global.securityContext.allowPrivilegeEscalation=false' \
        --set 'global.securityContext.capabilities.drop[0]=ALL' \
        --set 'global.securityContext.seccompProfile.type=RuntimeDefault' \
        --set 'global.resources.limits.cpu=100m' \
        --set 'global.resources.requests.cpu=100m' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse4-config") |
              .securityContext' | tee -a /dev/stderr)
    [ "${actual}" = '{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"runAsNonRoot":true,"runAsUser":999,"seccompProfile":{"type":"RuntimeDefault"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse4-config") |
              .resources' | tee -a /dev/stderr)
    [ "${actual}" = '{"limits":{"cpu":"100m"},"requests":{"cpu":"100m"}}' ]

    # No init container is left without the settings Pod Security "restricted" asks for
    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            [.spec.template.spec.initContainers[] | select(
                .securityContext.allowPrivilegeEscalation != false or
                (.securityContext.capabilities.drop | @json) != "[\"ALL\"]" or
                .securityContext.runAsNonRoot != true or
                .securityContext.seccompProfile.type != "RuntimeDefault") |
              .name]' | tee -a /dev/stderr)
    [ "${actual}" = '[]' ]
}

@test "StatefulSet/mse4/persistence: server.securityContext overrides global for mse4-config" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse4.enabled=true' \
        --set 'server.mse4.persistence.enabled=true' \
        --set 'global.securityContext.hello=world' \
        --set 'server.securityContext.runAsUser=1000' \
        --set 'global.resources.limits.cpu=100m' \
        --set 'global.resources.requests.cpu=100m' \
        --set 'server.resources.limits.cpu=500m' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse4-config") |
              .securityContext' | tee -a /dev/stderr)
    [ "${actual}" = '{"hello":"world","runAsNonRoot":true,"runAsUser":1000}' ]

    local server=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[] | select(.name == "'"$chart"'") |
              .securityContext' | tee -a /dev/stderr)
    [ "${actual}" = "${server}" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse4-config") |
              .resources' | tee -a /dev/stderr)
    [ "${actual}" = '{"limits":{"cpu":"500m"},"requests":{"cpu":"100m"}}' ]

    local server=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[] | select(.name == "'"$chart"'") |
              .resources' | tee -a /dev/stderr)
    [ "${actual}" = "${server}" ]
}

@test "StatefulSet/mse4/persistence: mse4-config has no resources by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse4.enabled=true' \
        --set 'server.mse4.persistence.enabled=true' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse4-config") |
              .resources' | tee -a /dev/stderr)
    [ "${actual}" = 'null' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "mse4-config") |
              .securityContext' | tee -a /dev/stderr)
    [ "${actual}" = '{"runAsNonRoot":true,"runAsUser":999}' ]
}

@test "StatefulSet/mse4/persistence: can be enabled with custom values" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.mse4.enabled=true' \
        --set 'server.mse4.persistence.enabled=true' \
        --set 'server.mse4.persistence.mountPath=/data1/mse4' \
        --set 'server.mse4.persistence.storageSize=100G' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.volumeClaimTemplates[]? | select(.metadata.name == "release-name-mse4") |
            .spec' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"accessModes":["ReadWriteOnce"],"resources":{"requests":{"storage":"100G"}}}' ]

    local containerObject=$(echo "$object" |
        yq -r '.spec.template.spec.containers[] | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$containerObject" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-mse4")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-mse4","mountPath":"/data1/mse4"}' ]
}

@test "StatefulSet/agent/persistence: can be enabled" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=StatefulSet" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.persistence.enabled=true' \
        --set 'server.agent.persistence.storageSize=1G' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .volumeMounts[]? | select(.name == "release-name-varnish-controller")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-varnish-controller","mountPath":"/var/lib/varnish-controller"}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.volumeClaimTemplates[]? |
            select(.metadata.name == "release-name-varnish-controller") |
            .spec' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"accessModes":["ReadWriteOnce"],"resources":{"requests":{"storage":"1G"}}}' ]
}

@test "StatefulSet/agent/persistence: can be enabled with volume name" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=StatefulSet" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.persistence.enableWithVolumeName=my-varnish-controller-volume' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .volumeMounts[]? | select(.name == "my-varnish-controller-volume")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"my-varnish-controller-volume","mountPath":"/var/lib/varnish-controller"}' ]
}

@test "StatefulSet/agent/persistence: no annotations by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=StatefulSet" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.persistence.enabled=true' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.volumeClaimTemplates[]? |
            select(.metadata.name == "release-name-varnish-controller") |
            .metadata | has("annotations")' |
            tee -a /dev/stderr)
    [ "${actual}" == 'false' ]
}

@test "StatefulSet/agent/persistence: can be configured with annotations" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=StatefulSet" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.persistence.enabled=true' \
        --set 'server.agent.persistence.annotations.foo=bar' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.volumeClaimTemplates[]? |
            select(.metadata.name == "release-name-varnish-controller") |
            .metadata.annotations' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"foo":"bar"}' ]
}

@test "StatefulSet/agent/persistence: can be configured with annotations as templated string" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local annotations='
release-name: {{ .Release.Name }}
'

    local object=$((helm template \
        --set "server.kind=StatefulSet" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.persistence.enabled=true' \
        --set "server.agent.persistence.annotations=${annotations}" \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.volumeClaimTemplates[]? |
            select(.metadata.name == "release-name-varnish-controller") |
            .metadata.annotations' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"release-name":"release-name"}' ]
}

@test "StatefulSet/extraVolumeClaimTemplates: disabled by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=StatefulSet" \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.volumeClaimTemplates' | tee -a /dev/stderr)
    [ "${actual}" == 'null' ]
}

@test "StatefulSet/extraVolumeClaimTemplates: can be configured" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=StatefulSet" \
        --set "server.extraVolumeClaimTemplates[0].metadata.name=hello-pv" \
        --set "server.extraVolumeClaimTemplates[0].spec.accessModes[0]=ReadWriteOnce" \
        --set "server.extraVolumeClaimTemplates[0].spec.resources.requests.storage=10Gi" \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.volumeClaimTemplates' | tee -a /dev/stderr)
    [ "${actual}" == '[{"metadata":{"name":"hello-pv"},"spec":{"accessModes":["ReadWriteOnce"],"resources":{"requests":{"storage":"10Gi"}}}}]' ]
}

@test "StatefulSet/extraVolumeClaimTemplates: can be configured with persistency" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=StatefulSet" \
        --set "server.agent.enabled=true" \
        --set "server.mse.persistence.enabled=true" \
        --set "server.agent.persistence.enabled=true" \
        --set "server.extraVolumeClaimTemplates[0].metadata.name=hello-pv" \
        --set "server.extraVolumeClaimTemplates[0].spec.accessModes[0]=ReadWriteOnce" \
        --set "server.extraVolumeClaimTemplates[0].spec.resources.requests.storage=10Gi" \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local appVersion=$(app_version)
    local actual=$(echo "$object" |
        yq -o=json -I=0 '.spec.volumeClaimTemplates[]| select(.metadata.name == "hello-pv")' | tee -a /dev/stderr)
    [ "${actual}" == '{"metadata":{"name":"hello-pv"},"spec":{"accessModes":["ReadWriteOnce"],"resources":{"requests":{"storage":"10Gi"}}}}' ]
}

@test "StatefulSet/extraVolumeClaimTemplates: can be configured with templated string" {
    cd "$(chart_dir)"

    local volumeClaimTemplates='
- metadata:
    name: {{ .Release.Name }}-pv
  spec:
    accessModes: ["ReadWriteOnce"]
    resources:
      requests:
        storage: "10Gi"
'

    local object=$((helm template \
        --set "server.kind=StatefulSet" \
        --set "server.extraVolumeClaimTemplates=${volumeClaimTemplates}" \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.volumeClaimTemplates[] | select (.metadata.name == "release-name-pv")' | tee -a /dev/stderr)
    [ "${actual}" == '{"metadata":{"name":"release-name-pv"},"spec":{"accessModes":["ReadWriteOnce"],"resources":{"requests":{"storage":"10Gi"}}}}' ]
}

@test "StatefulSet/extraVolumeClaimTemplates: can be configured with templated string with persistency" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local volumeClaimTemplates='
- metadata:
    name: {{ .Release.Name }}-pv
  spec:
    accessModes: ["ReadWriteOnce"]
    resources:
      requests:
        storage: "10Gi"
'

    local object=$((helm template \
        --set "server.kind=StatefulSet" \
        --set "server.agent.enabled=true" \
        --set "server.mse.persistence.enabled=true" \
        --set "server.agent.persistence.enabled=true" \
        --set "server.extraVolumeClaimTemplates=${volumeClaimTemplates}" \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local appVersion=$(app_version)
    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.volumeClaimTemplates[] | select (.metadata.name == "release-name-pv")' | tee -a /dev/stderr)
    [ "${actual}" == '{"metadata":{"name":"release-name-pv"},"spec":{"accessModes":["ReadWriteOnce"],"resources":{"requests":{"storage":"10Gi"}}}}' ]
}

@test "StatefulSet/agent/persistence: PVC kept when agent disabled" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    # volumeClaimTemplates cannot change on an existing StatefulSet, so
    # disabling the agent must not drop its PVC.
    local object=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.agent.enabled=false' \
        --set 'server.agent.persistence.enabled=true' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r '.spec.volumeClaimTemplates[]? | select(.metadata.name == "release-name-varnish-controller") | .metadata.name' |
            tee -a /dev/stderr)
    [ "${actual}" = "release-name-varnish-controller" ]
}

# Kubernetes does not allow updating volumeClaimTemplates, so their labels must
# not change with the chart version or appVersion.
claim_labels() {
    local claim=$1
    shift
    (helm template \
        --set 'server.kind=StatefulSet' \
        "$@" \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) |
        tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.volumeClaimTemplates[]? | select(.metadata.name == "'"${claim}"'") |
            .metadata.labels' |
        tee -a /dev/stderr
}

@test "StatefulSet/mse/persistence: claim labels do not carry versions" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$(claim_labels release-name-mse \
        --set 'server.mse.persistence.enabled=true')
    [ "${actual}" = '{"app.kubernetes.io/name":"'"${chart}"'","app.kubernetes.io/instance":"release-name"}' ]
}

@test "StatefulSet/mse4/persistence: claim labels do not carry versions" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$(claim_labels release-name-mse4 \
        --set 'server.mse4.enabled=true' \
        --set 'server.mse4.persistence.enabled=true')
    [ "${actual}" = '{"app.kubernetes.io/name":"'"${chart}"'","app.kubernetes.io/instance":"release-name"}' ]
}

@test "StatefulSet/agent/persistence: claim labels do not carry versions" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$(claim_labels release-name-varnish-controller \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.persistence.enabled=true' \
        --set 'server.agent.persistence.storageSize=1G')
    [ "${actual}" = '{"app.kubernetes.io/name":"'"${chart}"'","app.kubernetes.io/instance":"release-name"}' ]
}

@test "StatefulSet/mse/persistence: claim labels keep user labels" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$(claim_labels release-name-mse \
        --set 'server.mse.persistence.enabled=true' \
        --set 'server.mse.persistence.labels.tier=cache')
    [ "${actual}" = '{"app.kubernetes.io/name":"'"${chart}"'","app.kubernetes.io/instance":"release-name","tier":"cache"}' ]
}

@test "StatefulSet/mse/persistence: claim labels keep user labels as templated string" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$(claim_labels release-name-mse \
        --set 'server.mse.persistence.enabled=true' \
        --set-string 'server.mse.persistence.labels=tier: {{ .Release.Name }}')
    [ "${actual}" = '{"app.kubernetes.io/name":"'"${chart}"'","app.kubernetes.io/instance":"release-name","tier":"release-name"}' ]
}

@test "StatefulSet/mse4/persistence: claim labels keep user labels" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$(claim_labels release-name-mse4 \
        --set 'server.mse4.enabled=true' \
        --set 'server.mse4.persistence.enabled=true' \
        --set 'server.mse4.persistence.labels.tier=cache')
    [ "${actual}" = '{"app.kubernetes.io/name":"'"${chart}"'","app.kubernetes.io/instance":"release-name","tier":"cache"}' ]
}

@test "StatefulSet/agent/persistence: claim labels keep user labels" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$(claim_labels release-name-varnish-controller \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.persistence.enabled=true' \
        --set 'server.agent.persistence.storageSize=1G' \
        --set 'server.agent.persistence.labels.tier=cache')
    [ "${actual}" = '{"app.kubernetes.io/name":"'"${chart}"'","app.kubernetes.io/instance":"release-name","tier":"cache"}' ]
}

@test "StatefulSet/serviceName: defaults to the fullname" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=StatefulSet' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.spec.serviceName' | tee -a /dev/stderr)

    [ "${actual}" == "release-name-${chart}" ]
}

@test "StatefulSet/serviceName: empty value falls back to the fullname" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set-string 'server.serviceName=' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.spec.serviceName' | tee -a /dev/stderr)

    [ "${actual}" == "release-name-${chart}" ]
}

@test "StatefulSet/serviceName: can be configured" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.serviceName=release-name-peers' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.spec.serviceName' | tee -a /dev/stderr)

    [ "${actual}" == "release-name-peers" ]
}

@test "StatefulSet/serviceName: stays a string" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set-string 'server.serviceName=true' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.spec.serviceName | tag + " " + .' | tee -a /dev/stderr)

    [ "${actual}" == "!!str true" ]
}

@test "StatefulSet/serviceName: keeps the fullname when the Service is disabled" {
    cd "$(chart_dir)"

    # The field is immutable, so the default cannot follow server.service.enabled
    # in 1.x: the name stays the same and no Service of that name is rendered.
    local rendered=$(helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.service.enabled=false' \
        --namespace default \
        . || render_failed)

    local actual=$(echo "${rendered}" | tee -a /dev/stderr |
        yq -r 'select(.kind == "StatefulSet") | .spec.serviceName' | tee -a /dev/stderr)
    [ "${actual}" == "release-name-${chart}" ]

    local services=$(echo "${rendered}" |
        yq -r 'select(.kind == "Service" and .metadata.name == "release-name-'"${chart}"'") | .metadata.name' |
        tee -a /dev/stderr)
    [ "${services}" == "" ]
}

@test "StatefulSet/serviceName: can be configured when the Service is disabled" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set 'server.service.enabled=false' \
        --set 'server.serviceName=existing-headless' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.spec.serviceName' | tee -a /dev/stderr)

    [ "${actual}" == "existing-headless" ]
}

@test "StatefulSet/serviceName: is not rendered as a template" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.kind=StatefulSet' \
        --set-json 'server.serviceName="{{ .Release.Name }}-peers"' \
        --namespace default \
        --show-only templates/statefulset.yaml \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.spec.serviceName' | tee -a /dev/stderr)

    [ "${actual}" == "{{ .Release.Name }}-peers" ]
}
