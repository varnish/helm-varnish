#!/usr/bin/env bats

load ../unit/_helpers

kind=${kind:-}
template=${template:-}
chart=$(chart_name)
default_fsgroup=$(yq -r '.global.podSecurityContext.fsGroup' < "$(chart_dir)/values.yaml")
default_uid=$(yq -r '.global.securityContext.runAsUser' < "$(chart_dir)/values.yaml")

teardown() {
    # Set by tests that need a file inside the chart
    if [ -n "${tls_file:-}" ]; then
        rm -f "$(chart_dir)/${tls_file}"
    fi
    check_render
}

@test "${kind}: inherits imagePullSecret from global" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'global.imagePullSecrets[0].name=quay.io-varnish-software' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.imagePullSecrets' | tee -a /dev/stderr)
    [ "${actual}" == '[{"name":"quay.io-varnish-software"}]' ]
}

@test "${kind}: can enable serviceAccount" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'serviceAccount.create=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.serviceAccountName' | tee -a /dev/stderr)
    [ "${actual}" == "release-name-${chart}" ]
}

@test "${kind}: use default serviceAccount when disabled" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'serviceAccount.create=false' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.serviceAccountName' | tee -a /dev/stderr)
    [ "${actual}" == "default" ]
}

@test "${kind}: inherits securityContext from global" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'global.podSecurityContext.hello=world' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.securityContext' | tee -a /dev/stderr)

    # Note: values.yaml sets a default 'global.podSecurityContext.fsGroup';
    # we're testing that the values are merged and not replaced.
    [ "${actual}" == '{"fsGroup":'"${default_fsgroup}"',"hello":"world"}' ]
}

@test "${kind}: inherits securityContext from global and server" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'global.securityContext.hello=world' \
        --set 'server.securityContext.runAsUser=1000' \
        --set 'server.securityContext.foo=bar' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .securityContext' | tee -a /dev/stderr)

    # Note: values.yaml has 'global.securityContext.runAsNonRoot=true' as the default;
    # we're testing that the values are merged and not replaced.
    [ "${actual}" == '{"foo":"bar","hello":"world","runAsNonRoot":true,"runAsUser":1000}' ]
}

@test "${kind}: inherits securityContext from global and server with global as a templated string" {
    cd "$(chart_dir)"

    local securityContext="
release-name: {{ .Release.Name }}
release-namespace: {{ .Release.Namespace }}
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set "global.securityContext=${securityContext}" \
        --set 'server.securityContext.runAsUser=1000' \
        --set 'server.securityContext.foo=bar' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .securityContext' | tee -a /dev/stderr)

    [ "${actual}" == '{"foo":"bar","release-name":"release-name","release-namespace":"default","runAsUser":1000}' ]
}

@test "${kind}: inherits securityContext from global and server with server as a templated string" {
    cd "$(chart_dir)"

    local securityContext="
release-name: {{ .Release.Name }}
release-namespace: {{ .Release.Namespace }}
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'global.securityContext.hello=world' \
        --set "server.securityContext=${securityContext}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .securityContext' | tee -a /dev/stderr)

    # Note: values.yaml has 'global.securityContext.runAsNonRoot=true' as the default;
    # we're testing that the values are merged and not replaced.
    [ "${actual}" == '{"hello":"world","release-name":"release-name","release-namespace":"default","runAsNonRoot":true,"runAsUser":'"${default_uid}"'}' ]
}

@test "${kind}: inherits securityContext from global and server with both as a templated string" {
    cd "$(chart_dir)"

    local securityContext="
release-name: {{ .Release.Name }}
release-namespace: to-be-override
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set "global.securityContext=${securityContext}" \
        --set 'server.securityContext=release-namespace: {{ .Release.Namespace }}' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .securityContext' | tee -a /dev/stderr)

    # Note: values.yaml has 'global.securityContext.runAsNonRoot=true' as the default;
    # we're testing that the values are merged and not replaced.
    [ "${actual}" == '{"release-name":"release-name","release-namespace":"default"}' ]
}

@test "${kind}: inherits labels from server" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.labels.hello=varnish' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.metadata.labels.hello' |
            tee -a /dev/stderr)
    [ "${actual}" == "varnish" ]
}

@test "${kind}: inherits labels from server as templated string" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.labels=hello: {{ .Release.Name }}' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.metadata.labels.hello' |
            tee -a /dev/stderr)
    [ "${actual}" == "release-name" ]
}

@test "${kind}: inherits annotations from server" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.annotations.hello=varnish' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.metadata.annotations.hello' |
            tee -a /dev/stderr)
    [ "${actual}" == "varnish" ]
}

@test "${kind}: inherits annotations from server as templated string" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.annotations=hello: {{ .Release.Name }}' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.metadata.annotations.hello' |
            tee -a /dev/stderr)
    [ "${actual}" == "release-name" ]
}

@test "${kind}: inherits podAnnotations from server" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.podAnnotations.hello=varnish' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations.hello' |
            tee -a /dev/stderr)
    [ "${actual}" == "varnish" ]
}

@test "${kind}: inherits podAnnotations from server as templated string" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.podAnnotations=hello: {{ .Release.Name }}' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations.hello' |
            tee -a /dev/stderr)
    [ "${actual}" == "release-name" ]
}

@test "${kind}: inherits podLabels from global and server" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'global.podLabels.foo=bar' \
        --set 'server.podLabels.hello=varnish' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.labels' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"app.kubernetes.io/instance":"release-name","app.kubernetes.io/name":"'"${chart}"'","foo":"bar","hello":"varnish"}' ]
}

@test "${kind}: inherits podLabels from global and server with global as templated string" {
    cd "$(chart_dir)"

    local labels="
release-name: {{ .Release.Name }}
release-namespace: to-be-override
"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "global.podLabels=${labels}" \
        --set 'server.podLabels.release-namespace=varnish' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.labels' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"app.kubernetes.io/instance":"release-name","app.kubernetes.io/name":"'"${chart}"'","release-name":"release-name","release-namespace":"varnish"}' ]
}

@test "${kind}: inherits podLabels from global and server with server as templated string" {
    cd "$(chart_dir)"

    local labels="
release-name: {{ .Release.Name }}
release-namespace: {{ .Release.Namespace }}
"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'global.podLabels.release-namespace=to-be-override' \
        --set "server.podLabels=${labels}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.labels' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"app.kubernetes.io/instance":"release-name","app.kubernetes.io/name":"'"${chart}"'","release-name":"release-name","release-namespace":"default"}' ]
}

@test "${kind}: labels, annotations, securityContext and resources leave the values untouched" {
    cd "$(chart_dir)"

    # The helpers are included twice from an extraManifests template, which
    # then prints what is left in .Values.server.
    local values="${BATS_TEST_TMPDIR}/values.yaml"
    cat <<'EOF' > "$values"
global:
  labels: {team: web}
  podAnnotations: {scrape: "true"}
server:
  labels: {hello: varnish}
  annotations: {note: a}
  podLabels: {tier: edge}
  podAnnotations: {owner: me}
  securityContext: {readOnlyRootFilesystem: true}
  resources: {limits: {cpu: "1"}}
extraManifests:
  - name: values
    data: |
      first: {{ list (include "varnish-common.serverLabels" .) (include "varnish-common.serverAnnotations" .) (include "varnish-common.podLabels" .) (include "varnish-common.podAnnotations" .) (include "varnish-common.securityContext" (merge (dict "section" "server") .)) (include "varnish-common.resources" (merge (dict "section" "server") .)) | toJson | sha256sum }}
      second: {{ list (include "varnish-common.serverLabels" .) (include "varnish-common.serverAnnotations" .) (include "varnish-common.podLabels" .) (include "varnish-common.podAnnotations" .) (include "varnish-common.securityContext" (merge (dict "section" "server") .)) (include "varnish-common.resources" (merge (dict "section" "server") .)) | toJson | sha256sum }}
      server: {{ pick .Values.server "labels" "annotations" "podLabels" "podAnnotations" "securityContext" "resources" | toJson }}
EOF

    local object=$((helm template \
        -f "$values" \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only templates/extra.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local first=$(echo "$object" | yq -r '.first')
    local second=$(echo "$object" | yq -r '.second')
    [ -n "${first}" ]
    [ "${first}" == "${second}" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.server' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"annotations":{"note":"a"},"labels":{"hello":"varnish"},"podAnnotations":{"owner":"me"},"podLabels":{"tier":"edge"},"resources":{"limits":{"cpu":"1"}},"securityContext":{"readOnlyRootFilesystem":true}}' ]
}

@test "${kind}: podLabels cannot change a selector label" {
    cd "$(chart_dir)"

    run helm template \
        --set "server.kind=${kind}" \
        --set 'server.podLabels.app\.kubernetes\.io/name=other' \
        --namespace default \
        --show-only ${template} \
        .
    [ "$status" -ne 0 ]
    [[ "$output" == *"'server.podLabels' cannot set 'app.kubernetes.io/name', it is managed by the chart"* ]]

    run helm template \
        --set "server.kind=${kind}" \
        --set 'global.podLabels.app\.kubernetes\.io/instance=other' \
        --namespace default \
        --show-only ${template} \
        .
    [ "$status" -ne 0 ]
    [[ "$output" == *"'global.podLabels' cannot set 'app.kubernetes.io/instance', it is managed by the chart"* ]]

    run helm template \
        --set "server.kind=${kind}" \
        --set 'server.podLabels=app.kubernetes.io/instance: {{ .Release.Namespace }}' \
        --namespace default \
        --show-only ${template} \
        .
    [ "$status" -ne 0 ]
    [[ "$output" == *"'server.podLabels' cannot set 'app.kubernetes.io/instance', it is managed by the chart"* ]]
}

@test "${kind}: podLabels can leave a selector label empty or null" {
    cd "$(chart_dir)"

    # An empty value never reached the Pod: it counts as unset and the chart's
    # value is used.
    for args in \
        '--set=server.podLabels.app\.kubernetes\.io/name=' \
        '--set=global.podLabels.app\.kubernetes\.io/instance=' \
        '--set-json=server.podLabels={"app.kubernetes.io/name":null,"tier":"edge"}' \
        '--set-json=global.podLabels={"app.kubernetes.io/instance":null,"tier":"edge"}' \
        '--set=server.podLabels=app.kubernetes.io/name: ""' \
        '--set=global.podLabels=app.kubernetes.io/instance: null'; do
        local object=$((helm template \
            --set "server.kind=${kind}" \
            "${args}" \
            --namespace default \
            --show-only ${template} \
            . || render_failed) |
            tee -a /dev/stderr)

        local actual=$(echo "$object" |
            yq -r -o=json -I=0 '.spec.template.metadata.labels | del(.tier)' |
                tee -a /dev/stderr)
        [ "${actual}" == '{"app.kubernetes.io/instance":"release-name","app.kubernetes.io/name":"'"${chart}"'"}' ]

        local actual=$(echo "$object" |
            yq -r -o=json -I=0 '.spec.selector.matchLabels | sort_keys(.)' |
                tee -a /dev/stderr)
        [ "${actual}" == '{"app.kubernetes.io/instance":"release-name","app.kubernetes.io/name":"'"${chart}"'"}' ]
    done
}

@test "${kind}: labels can change a selector label on the workload only" {
    cd "$(chart_dir)"

    # What chart 1.11.0 rendered: the workload's own labels take the value,
    # the selector and the Pod labels keep the chart's.
    local app_version=$(yq -r '.appVersion' < Chart.yaml)
    local chart_version=$(yq -r '.version' < Chart.yaml)
    local selector='{"app.kubernetes.io/instance":"release-name","app.kubernetes.io/name":"'"${chart}"'"}'

    for t in \
        'server.labels.app\.kubernetes\.io/name:other:release-name' \
        'global.labels.app\.kubernetes\.io/name:other:release-name' \
        'server.labels.app\.kubernetes\.io/instance:'"${chart}"':other' \
        'global.labels.app\.kubernetes\.io/instance:'"${chart}"':other'; do
        local key=${t%%:*}
        local expected=${t#*:}
        local name=${expected%%:*}
        local instance=${expected##*:}

        local object=$((helm template \
            --set "server.kind=${kind}" \
            --set "${key}=other" \
            --namespace default \
            --show-only ${template} \
            . || render_failed) |
            tee -a /dev/stderr)

        local actual=$(echo "$object" |
            yq -r -o=json -I=0 '.metadata.labels | sort_keys(.)' |
                tee -a /dev/stderr)
        [ "${actual}" == '{"app.kubernetes.io/instance":"'"${instance}"'","app.kubernetes.io/managed-by":"Helm","app.kubernetes.io/name":"'"${name}"'","app.kubernetes.io/version":"'"${app_version}"'","helm.sh/chart":"'"${chart}-${chart_version}"'"}' ]

        local actual=$(echo "$object" |
            yq -r -o=json -I=0 '.spec.selector.matchLabels | sort_keys(.)' |
                tee -a /dev/stderr)
        [ "${actual}" == "${selector}" ]

        local actual=$(echo "$object" |
            yq -r -o=json -I=0 '.spec.template.metadata.labels | sort_keys(.)' |
                tee -a /dev/stderr)
        [ "${actual}" == "${selector}" ]
    done
}

@test "${kind}: podLabels can repeat a selector label with the same value" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'nameOverride=web' \
        --set 'server.podLabels.app\.kubernetes\.io/name=web' \
        --set 'global.podLabels.app\.kubernetes\.io/instance=release-name' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.labels' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"app.kubernetes.io/instance":"release-name","app.kubernetes.io/name":"web"}' ]

    local actual=$(echo "$object" |
        yq -r '.spec.selector.matchLabels."app.kubernetes.io/name"' |
            tee -a /dev/stderr)
    [ "${actual}" == "web" ]

    local actual=$(echo "$object" |
        yq -r '.metadata.labels."app.kubernetes.io/instance"' |
            tee -a /dev/stderr)
    [ "${actual}" == "release-name" ]
}

@test "${kind}: labels and podLabels stay apart" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.labels.workload=a' \
        --set 'global.labels.team=web' \
        --set 'server.podLabels.tier=edge' \
        --set 'global.podLabels.zone=b' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.labels' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"app.kubernetes.io/instance":"release-name","app.kubernetes.io/name":"'"${chart}"'","tier":"edge","zone":"b"}' ]

    local actual=$(echo "$object" |
        yq -r '.metadata.labels | [has("tier"), has("zone"), has("workload"), has("team")] | join(",")' |
            tee -a /dev/stderr)
    [ "${actual}" == "false,false,true,true" ]
}

@test "${kind}: inherits default selector labels" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    # .metadata.labels

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.metadata.labels."app.kubernetes.io/name"' |
            tee -a /dev/stderr)
    [ "${actual}" == "${chart}" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.metadata.labels."app.kubernetes.io/instance"' |
            tee -a /dev/stderr)
    [ "${actual}" == "release-name" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.metadata.labels."app.kubernetes.io/version"' |
            tee -a /dev/stderr)
    [ "${actual}" != "" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.metadata.labels."app.kubernetes.io/managed-by"' |
            tee -a /dev/stderr)
    [ "${actual}" == "Helm" ]

    # .spec.selector.matchLabels

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.selector.matchLabels."app.kubernetes.io/name"' |
            tee -a /dev/stderr)
    [ "${actual}" == "${chart}" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.selector.matchLabels."app.kubernetes.io/instance"' |
            tee -a /dev/stderr)
    [ "${actual}" == "release-name" ]

    # .spec.template.metadata.labels

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.labels."app.kubernetes.io/name"' |
            tee -a /dev/stderr)
    [ "${actual}" == "${chart}" ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.labels."app.kubernetes.io/instance"' |
            tee -a /dev/stderr)
    [ "${actual}" == "release-name" ]
}

@test "${kind}/http: can be enabled" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=true' \
        --set 'server.http.port=8090' \
        --set 'server.http.podIP=false' \
        --set 'server.startupProbe.initialDelaySeconds=5' \
        --set 'server.readinessProbe.initialDelaySeconds=5' \
        --set 'server.livenessProbe.initialDelaySeconds=5' \
        --set-json 'server.livenessProbe.tcpSocket={}' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.ports[]? | select(.name == "http")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"http","containerPort":8090,"protocol":"TCP"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.startupProbe.tcpSocket.port' |
            tee -a /dev/stderr)
    [ "${actual}" == "8090" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.readinessProbe.tcpSocket.port' |
            tee -a /dev/stderr)
    [ "${actual}" == "8090" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe.tcpSocket.port' |
            tee -a /dev/stderr)
    [ "${actual}" == "8090" ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-a", "http=0.0.0.0:8090"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'http=0.0.0.0:8090' ]
}

@test "${kind}/http: listen address can be configured" {
   cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=true' \
        --set 'server.http.port=8090' \
        --set 'server.http.podIP=false' \
        --set 'server.http.address=127.0.0.2' \
        --set 'server.startupProbe.initialDelaySeconds=5' \
        --set 'server.readinessProbe.initialDelaySeconds=5' \
        --set 'server.livenessProbe.initialDelaySeconds=5' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-a", "http=127.0.0.2:8090"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'http=127.0.0.2:8090' ]
}


@test "${kind}/http: listen address can be configured to podIP" {
   cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=true' \
        --set 'server.http.port=8090' \
        --set 'server.http.podIP=true' \
        --set 'server.startupProbe.initialDelaySeconds=5' \
        --set 'server.readinessProbe.initialDelaySeconds=5' \
        --set 'server.livenessProbe.initialDelaySeconds=5' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-a", "http=$(POD_IP):8090"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'http=$(POD_IP):8090' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[] | select(.name == "POD_IP") | .valueFrom.fieldRef.fieldPath' |
            tee -a /dev/stderr)
    [ "${actual}" == 'status.podIP' ]
}

@test "${kind}/http: can be disabled" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=false' \
        --set 'server.startupProbe=' \
        --set 'server.readinessProbe=' \
        --set 'server.livenessProbe=' \
        --set 'server.service.enabled=false' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.ports[]? | select(.name == "http")' |
            tee -a /dev/stderr)
    [ "${actual}" == "" ]

    local actual=$(echo "$container" | yq -r -o=json -I=0 '.startupProbe' | tee -a /dev/stderr)
    [ "${actual}" == "null" ]

    local actual=$(echo "$container" | yq -r -o=json -I=0 '.readinessProbe' | tee -a /dev/stderr)
    [ "${actual}" == "null" ]

    local actual=$(echo "$container" | yq -r -o=json -I=0 '.livenessProbe' | tee -a /dev/stderr)
    [ "${actual}" == "null" ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c 'index(["-a", "http=0.0.0.0:6081"])' |
            tee -a /dev/stderr)
    [ "${actual}" == 'null' ]
}

@test "${kind}/startupProbe: can be configured with only httpGet" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.startupProbe.httpGet.path=/health' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") | .startupProbe' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/health"}}' ]
}

@test "${kind}/startupProbe: can be configured with only tcpSocket" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.startupProbe.tcpSocket.port=6081' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") | .startupProbe' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"tcpSocket":{"port":6081}}' ]
}

@test "${kind}/readinessProbe: can be configured with only httpGet" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.readinessProbe.httpGet.path=/health' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe | pick(["tcpSocket","httpGet"])' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/health"}}' ]
}

@test "${kind}/livenessProbe: can be configured with only httpGet" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.livenessProbe.httpGet.path=/health' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .livenessProbe | pick(["tcpSocket","httpGet"])' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/health"}}' ]
}

@test "${kind}/http: cannot be disabled without disabling startupProbe" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=false' \
        --set 'server.startupProbe.initialDelaySeconds=' \
        --set 'server.readinessProbe=' \
        --set 'server.livenessProbe=' \
        --set 'server.service.enabled=false' \
        --namespace default \
        --show-only ${template} \
        . || true) 2>&1 |
        tee -a /dev/stderr)
    [[ "${actual}" == *"'server.startupProbe' needs a listener to probe"* ]]
}

@test "${kind}/http: cannot be disabled without disabling readinessProbe" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=false' \
        --set 'server.livenessProbe=' \
        --set 'server.service.enabled=false' \
        --namespace default \
        --show-only ${template} \
        . || true) 2>&1 |
        tee -a /dev/stderr)
    [[ "${actual}" == *"'server.readinessProbe' needs a listener to probe"* ]]
}

@test "${kind}/http: can be disabled with the default livenessProbe" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.workDir=-' \
        --set 'server.http.enabled=false' \
        --set 'server.readinessProbe=' \
        --set 'server.service.enabled=false' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)

    [ "${actual}" == '{"exec":{"command":["/bin/sh","-c","exec varnishadm -n \"$VARNISH_WORKDIR\" ping"]}}' ]
}

@test "${kind}/http: disabling it with a tcpSocket livenessProbe needs a listener" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=false' \
        --set 'server.readinessProbe=' \
        --set-json 'server.livenessProbe.tcpSocket={}' \
        --set 'server.service.enabled=false' \
        --namespace default \
        --show-only ${template} \
        . || true) 2>&1 |
        tee -a /dev/stderr)
    [[ "${actual}" == *"'server.livenessProbe' needs a listener to probe"* ]]
}

@test "${kind}/service: fails with no listener" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=false' \
        --set 'server.readinessProbe=' \
        --set 'server.livenessProbe=' \
        --namespace default \
        --show-only ${template} \
        . || true) 2>&1 |
        tee -a /dev/stderr)
    [[ "${actual}" == *"The Service has no port"* ]]
}

@test "${kind}/tls: can be enabled" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.tls.enabled=true' \
        --set 'server.tls.port=8443' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-tls"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'null' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-tls")' |
            tee -a /dev/stderr)
    [ "${actual}" = '' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.ports[]? | select(.name == "https")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"https","containerPort":8443,"protocol":"TCP"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_TLS_CFG") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == "true" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-tls")' |
            tee -a /dev/stderr)
    [ "${actual}" == "" ]
}

@test "${kind}/tls: can be enabled with custom config" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.tls.enabled=true' \
        --set 'server.tls.config=test' \
        --set 'server.tls.port=8443' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-tls"' |
            tee -a /dev/stderr)
    [ "${actual}" = '9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-tls")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-tls","configMap":{"name":"release-name-'"${chart}"'-tls"}}' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_TLS_CFG") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == "/etc/varnish/tls.conf" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-tls")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-tls","mountPath":"/etc/varnish/tls.conf","subPath":"tls.conf"}' ]
}

@test "${kind}/tls: can be enabled with custom config file" {
    cd "$(chart_dir)"

    # .Files.Get only sees files inside the chart and outside of test/ (see
    # .helmignore), the content is not validated by the chart
    tls_file=$(mktemp files/bats-tls-XXXXXX.conf)
    printf 'frontend = {\n  host = "*"\n  port = "443"\n}\n' >"${tls_file}"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.tls.enabled=true' \
        --set "server.tls.configFile=${tls_file}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.command' |
            tee -a /dev/stderr)
    [[ "${actual}" == *'"-A","/etc/varnish/tls.conf"'* ]]
    [[ "${actual}" != *'https='* ]]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_TLS_CFG") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == "/etc/varnish/tls.conf" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-tls")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-tls","mountPath":"/etc/varnish/tls.conf","subPath":"tls.conf"}' ]
}

@test "${kind}/tls: not enabled by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-tls"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'null' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.ports[]? | select(.name == "https")' |
            tee -a /dev/stderr)
    [ "${actual}" == "" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_TLS_CFG")' |
            tee -a /dev/stderr)
    [ "${actual}" == "" ]
}

@test "${kind}/tls-only: default values plus server.http.enabled=false and server.tls.enabled=true render" {
    cd "$(chart_dir)"

    local objects=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=false' \
        --set 'server.tls.enabled=true' \
        --namespace default \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$objects" |
        yq -r 'select(.kind == "'"${kind}"'") | .kind' |
            tee -a /dev/stderr)
    [ "${actual}" == "${kind}" ]

    local actual=$(echo "$objects" |
        yq -r -o=json -I=0 'select(.kind == "Service") | .spec.ports' |
            tee -a /dev/stderr)
    [ "${actual}" == '[{"name":"https","port":443,"targetPort":6443}]' ]

    local container=$(echo "$objects" |
        yq -r -o=json -I=0 '
            select(.kind == "'"${kind}"'") |
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.ports | map(.name)' |
            tee -a /dev/stderr)
    [ "${actual}" == '["https"]' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.command' |
            tee -a /dev/stderr)
    [[ "${actual}" == *'"-a","https=0.0.0.0:6443,https"'* ]]
    [[ "${actual}" != *'http='* ]]
}

@test "${kind}/tls-only: probes target server.tls.port" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=false' \
        --set 'server.tls.enabled=true' \
        --set 'server.tls.port=8443' \
        --set 'server.startupProbe.periodSeconds=5' \
        --set-json 'server.livenessProbe.tcpSocket={}' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            [.startupProbe, .livenessProbe, .readinessProbe] | map(.tcpSocket.port)' | tee -a /dev/stderr)

    [ "${actual}" == '[8443,8443,8443]' ]
}

@test "${kind}/tls-only: httpGet probe gets scheme HTTPS" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=false' \
        --set 'server.tls.enabled=true' \
        --set 'server.readinessProbe.httpGet.path=/healthz' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe.httpGet' | tee -a /dev/stderr)

    [ "${actual}" == '{"port":6443,"path":"/healthz","scheme":"HTTPS"}' ]
}

@test "${kind}/tls-only: a bare httpGet key gets scheme HTTPS" {
    cd "$(chart_dir)"

    local values="${BATS_TEST_TMPDIR}/values.yaml"
    printf 'server:\n  readinessProbe:\n    httpGet:\n  startupProbe:\n    httpGet:\n' > "${values}"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=false' \
        --set 'server.tls.enabled=true' \
        -f "${values}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            [.readinessProbe.httpGet, .startupProbe.httpGet]' | tee -a /dev/stderr)

    [ "${actual}" == '[{"port":6443,"path":"/","scheme":"HTTPS"},{"port":6443,"path":"/","scheme":"HTTPS"}]' ]
}

@test "${kind}/tls-only: an empty or null httpGet scheme gets scheme HTTPS" {
    cd "$(chart_dir)"

    for scheme in '""' 'null'; do
        local actual=$((helm template \
            --set "server.kind=${kind}" \
            --set 'server.http.enabled=false' \
            --set 'server.tls.enabled=true' \
            --set-json "server.readinessProbe.httpGet={\"path\":\"/healthz\",\"scheme\":${scheme}}" \
            --namespace default \
            --show-only ${template} \
            . || render_failed) | tee -a /dev/stderr |
            yq -r -o=json -I=0 '
                .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
                .readinessProbe.httpGet' | tee -a /dev/stderr)

        [ "${actual}" == '{"port":6443,"path":"/healthz","scheme":"HTTPS"}' ]
    done
}

@test "${kind}/tls-only: httpGet probe keeps the scheme set by the user" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=false' \
        --set 'server.tls.enabled=true' \
        --set 'server.readinessProbe.httpGet.path=/healthz' \
        --set 'server.readinessProbe.httpGet.scheme=HTTP' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe.httpGet.scheme' | tee -a /dev/stderr)

    [ "${actual}" == 'HTTP' ]
}

@test "${kind}/tls: httpGet probe keeps HTTP when both listeners are enabled" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.tls.enabled=true' \
        --set 'server.readinessProbe.httpGet.path=/healthz' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe.httpGet' | tee -a /dev/stderr)

    [ "${actual}" == '{"port":6081,"path":"/healthz"}' ]
}

@test "${kind}/tls-only: exec probe renders without any listener" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=false' \
        --set 'server.service.enabled=false' \
        --set 'server.livenessProbe=' \
        --set-string 'server.readinessProbe.exec.command[0]=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe | [.exec.command, .tcpSocket]' | tee -a /dev/stderr)

    [ "${actual}" == '[["true"],null]' ]
}

@test "${kind}/admin: enabled by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-T", "127.0.0.1:6082"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '127.0.0.1:6082' ]
}

@test "${kind}/admin: can be configured" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.admin.address=0.0.0.0' \
        --set 'server.admin.port=9999' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-T", "0.0.0.0:9999"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '0.0.0.0:9999' ]
}

@test "${kind}/admin: omitted when port is null" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.admin.port=null' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .command' |
            jq -r -c 'if . == null then "no command" else index(["-T"]) end' |
            tee -a /dev/stderr)
    [ "${actual}" == 'null' ]
}

@test "${kind}/admin: secret init container" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.securityContext.readOnlyRootFilesystem=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local server=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
        tee -a /dev/stderr)

    local init=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.initContainers[0]' |
        tee -a /dev/stderr)

    local actual=$(echo "$init" | yq -r '.name' | tee -a /dev/stderr)
    [ "${actual}" == "${chart}-secret" ]

    local actual=$(echo "$init" | yq -r '.image' | tee -a /dev/stderr)
    local expected=$(echo "$server" | yq -r '.image' | tee -a /dev/stderr)
    [ -n "${expected}" ]
    [ "${actual}" == "${expected}" ]

    local actual=$(echo "$init" | yq -r -o=json -I=0 '.securityContext' | tee -a /dev/stderr)
    local expected=$(echo "$server" | yq -r -o=json -I=0 '.securityContext' | tee -a /dev/stderr)
    [[ "${actual}" == *'"readOnlyRootFilesystem":true'* ]]
    [[ "${actual}" == *'"runAsUser":'"${default_uid}"* ]]
    [ "${actual}" == "${expected}" ]

    local actual=$(echo "$init" | yq -r -o=json -I=0 '.volumeMounts' | tee -a /dev/stderr)
    [ "${actual}" == '[{"name":"release-name-config-shared","mountPath":"/etc/varnish/shared"}]' ]

    local actual=$(echo "$init" | yq -r -o=json -I=0 '.command' | tee -a /dev/stderr)
    [ "${actual}" == '["sh","-c","umask 022; test -s /etc/varnish/shared/secret || head -c 32 /dev/urandom > /etc/varnish/shared/secret"]' ]
}

@test "${kind}/admin: secret init container comes before extraInitContainers" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraInitContainers[0].name=extra' \
        --set 'server.extraInitContainers[0].image=busybox' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '[.spec.template.spec.initContainers[].name]' |
        tee -a /dev/stderr)
    [ "${actual}" == '["'"${chart}"'-secret","extra"]' ]
}

@test "${kind}/admin: varnishd reads the generated secret by default" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .command' |
        jq -r -c '.[index("-S") + 1]' |
        tee -a /dev/stderr)
    [ "${actual}" == "/etc/varnish/shared/secret" ]
}

@test "${kind}/ttl: omitted when null" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.ttl=null' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .command' |
            jq -r -c 'if . == null then "no command" else index(["-t"]) end' |
            tee -a /dev/stderr)
    [ "${actual}" == 'null' ]
}

@test "${kind}/ttl: zero is kept" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.ttl=0' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .command' |
            jq -r -c '.[index(["-t", "0"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '0' ]
}

@test "${kind}/threads: omitted when null" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.minThreads=null' \
        --set 'server.maxThreads=null' \
        --set 'server.threadTimeout=null' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .command' |
            jq -r -c 'if . == null then "no command" else [.[] | select(startswith("thread_pool_"))] end' |
            tee -a /dev/stderr)
    [ "${actual}" == '[]' ]
}

@test "${kind}/workDir: no -n when empty" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.workDir=' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
        jq -r -c 'if . == null then "no command" else index(["-n"]) end' |
        tee -a /dev/stderr)
    [ "${actual}" == 'null' ]

    local actual=$(echo "$container" |
        yq -r '.env[]? | select(.name == "VARNISH_WORKDIR") | .name' |
        tee -a /dev/stderr)
    [ "${actual}" == '' ]
}

@test "${kind}/workDir: null is the same as empty" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.workDir=null' \
        --set-json 'server.varnishncsa.extraArgs=[]' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -o=json -I=0 '[.spec.template.spec.containers[]? | .command, .args, .env]' |
        tee -a /dev/stderr)
    [[ "${actual}" == '[["/usr/sbin/varnishd"'* ]]
    [[ "${actual}" != *'"-n"'* ]]
    [[ "${actual}" != *'nil'* ]]
    [[ "${actual}" != *'VARNISH_WORKDIR'* ]]
}

@test "${kind}/workDir: numeric value is used as is" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.workDir=1' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .command' |
        jq -r -c '.[index(["-n"]) + 1]' |
        tee -a /dev/stderr)
    [ "${actual}" == '1' ]
}

@test "${kind}/workDir: pod name with -" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.workDir=-' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
        jq -r -c '.[index(["-n"]) + 1]' |
        tee -a /dev/stderr)
    [ "${actual}" == '$(VARNISH_WORKDIR)' ]

    local actual=$(echo "$container" |
        yq -r '.env[]? | select(.name == "VARNISH_WORKDIR") | .valueFrom.fieldRef.fieldPath' |
        tee -a /dev/stderr)
    [ "${actual}" == 'metadata.name' ]
}

@test "${kind}/workDir: Cache default has no -n" {
    is_enterprise && skip "Varnish Cache only"
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .command' |
        jq -r -c 'if . == null then "no command" else index(["-n"]) end' |
        tee -a /dev/stderr)
    [ "${actual}" == 'null' ]
}

@test "${kind}/agent: fails with empty workDir" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    run helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'server.workDir=' \
        --namespace default \
        --show-only ${template} \
        .
    [ "$status" -ne 0 ]
    [[ "$output" == *"'server.workDir' cannot be empty when 'server.agent.enabled' is set"* ]]
}

@test "${kind}/extraListens: not configured by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .command' |
            jq -r -c '. as $cmd | indices("-a")[1]' |
            tee -a /dev/stderr)

    [ "${actual}" == "null" ]
}

@test "${kind}/extraListens: can be configured" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraListens[0].name=proxy' \
        --set 'server.extraListens[0].port=8088' \
        --set 'server.extraListens[0].proto=PROXY' \
        --set 'server.extraListens[1].name=proxy-sock' \
        --set 'server.extraListens[1].path=/tmp/varnish-proxy.sock' \
        --set 'server.extraListens[1].user=www' \
        --set 'server.extraListens[1].group=www' \
        --set 'server.extraListens[1].mode=0700' \
        --set 'server.extraListens[1].proto=PROXY' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-a", "proxy=:8088,PROXY"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'proxy=:8088,PROXY' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-a", "proxy-sock=/tmp/varnish-proxy.sock,user=www,group=www,mode=0700,PROXY"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'proxy-sock=/tmp/varnish-proxy.sock,user=www,group=www,mode=0700,PROXY' ]
}

@test "${kind}/extraListens: port can be configured partially" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraListens[0].name=althttp' \
        --set 'server.extraListens[0].port=8888' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-a", "althttp=:8888"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'althttp=:8888' ]
}

@test "${kind}/extraListens: path can be configured partially" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraListens[0].name=althttp' \
        --set 'server.extraListens[0].path=/tmp/varnish.sock' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-a", "althttp=/tmp/varnish.sock"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'althttp=/tmp/varnish.sock' ]
}

@test "${kind}/extraListens: path entry adds -a name=/path and no containerPort" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraListens[0].name=sock' \
        --set 'server.extraListens[0].path=/tmp/varnish.sock' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-a", "sock=/tmp/varnish.sock"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'sock=/tmp/varnish.sock' ]

    # A UNIX domain socket has no container port
    local actual=$(echo "$container" |
        yq -o=json -I=0 '.ports' |
            jq -c 'map(.name)' |
            tee -a /dev/stderr)
    [ "${actual}" == '["http"]' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.ports' |
            jq -c 'map(.containerPort)' |
            tee -a /dev/stderr)
    [ "${actual}" == '[6081]' ]
}

@test "${kind}/extraListens: mixed port and path entries render one container port" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraListens[0].name=proxy' \
        --set 'server.extraListens[0].port=8088' \
        --set 'server.extraListens[0].hostPort=8088' \
        --set 'server.extraListens[1].name=sock' \
        --set 'server.extraListens[1].path=/tmp/varnish.sock' \
        --set 'server.extraListens[1].hostPort=9999' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.ports' |
            jq -c 'map(.name)' |
            tee -a /dev/stderr)
    [ "${actual}" == '["http","extra-proxy"]' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.ports' |
            jq -c 'map(.containerPort)' |
            tee -a /dev/stderr)
    [ "${actual}" == '[6081,8088]' ]

    # hostPort only applies to TCP listens: the one of the path entry is dropped
    local actual=$(echo "$container" |
        yq -o=json -I=0 '.ports' |
            jq -c 'map(.hostPort)' |
            tee -a /dev/stderr)
    [ "${actual}" == '[null,8088]' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-a", "proxy=:8088"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'proxy=:8088' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-a", "sock=/tmp/varnish.sock"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'sock=/tmp/varnish.sock' ]
}

@test "${kind}/extraListens: path entry without name fails" {
    cd "$(chart_dir)"

    run helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraListens[0].path=/tmp/varnish.sock' \
        --namespace default \
        --show-only ${template} \
        .
    [ "$status" -ne 0 ]
    [[ "$output" == *"Name must be set in extraListens: 'server.extraListens[].name'"* ]]
}

@test "${kind}/extraEnvs: can be configured" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraEnvs.FOO=bar' \
        --set 'server.extraEnvs.BAZ=bax' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .env[]? | select(.name == "FOO")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FOO","value":"bar"}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .env[]? | select(.name == "BAZ")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"BAZ","value":"bax"}' ]
}

@test "${kind}/extraEnvs: can be configured as a templated string" {
    cd "$(chart_dir)"

    local extraEnvs="
- name: RELEASE_NAME
  value: {{ .Release.Name }}
- name: RELEASE_NAMESPACE
  value: {{ .Release.Namespace }}"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.extraEnvs=${extraEnvs}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .env[]? | select(.name == "RELEASE_NAME")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"RELEASE_NAME","value":"release-name"}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .env[]? | select(.name == "RELEASE_NAMESPACE")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"RELEASE_NAMESPACE","value":"default"}' ]
}


@test "${kind}/extraEnvs: can be configured as a list" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraEnvs[0].name=FOO' \
        --set 'server.extraEnvs[0].value=bar' \
        --set 'server.extraEnvs[1].name=BAZ' \
        --set 'server.extraEnvs[1].value=bax' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .env[]? | select(.name == "FOO")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FOO","value":"bar"}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .env[]? | select(.name == "BAZ")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"BAZ","value":"bax"}' ]
}

@test "${kind}/extraEnvs: can be configured as a list of non-value literalFrom" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraEnvs[0].name=FROM_CONFIGMAP' \
        --set 'server.extraEnvs[0].valueFrom.configMapKeyRef.name=my-configmap' \
        --set 'server.extraEnvs[0].valueFrom.configMapKeyRef.key=my-key' \
        --set 'server.extraEnvs[1].name=FROM_SECRET' \
        --set 'server.extraEnvs[1].valueFrom.secretKeyRef.name=my-secret' \
        --set 'server.extraEnvs[1].valueFrom.secretKeyRef.key=my-key' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .env[]? | select(.name == "FROM_CONFIGMAP")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FROM_CONFIGMAP","valueFrom":{"configMapKeyRef":{"key":"my-key","name":"my-configmap"}}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .env[]? | select(.name == "FROM_SECRET")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FROM_SECRET","valueFrom":{"secretKeyRef":{"key":"my-key","name":"my-secret"}}}' ]
}

@test "${kind}/settings: configured by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-t", "120"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '120' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-p", "thread_pool_min=50"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'thread_pool_min=50' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-p", "thread_pool_max=1000"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'thread_pool_max=1000' ]


    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-p", "thread_pool_timeout=120"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'thread_pool_timeout=120' ]
}

@test "${kind}/settings: can be configured" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.ttl=240' \
        --set 'server.minThreads=300' \
        --set 'server.maxThreads=5000' \
        --set 'server.threadTimeout=500' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-t", "240"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '240' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-p", "thread_pool_min=300"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'thread_pool_min=300' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-p", "thread_pool_max=5000"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'thread_pool_max=5000' ]


    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-p", "thread_pool_timeout=500"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'thread_pool_timeout=500' ]
}

@test "${kind}/command: can be configured" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.command=["/bin/sh", "-c", "exec varnishd -F"]' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") | .command' |
            tee -a /dev/stderr)
    [ "${actual}" == '["/bin/sh","-c","exec varnishd -F"]' ]
}

@test "${kind}/command: null uses the default command" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.command=null' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") | .command[0]' |
            tee -a /dev/stderr)
    [ "${actual}" == "/usr/sbin/varnishd" ]
}

@test "${kind}/extraArgs: not configured by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .command' |
            jq -r -c '. as $cmd | indices("-a") | length' |
            tee -a /dev/stderr)
    [ "${actual}" == "1" ]
}

@test "${kind}/extraArgs: can be configured" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraArgs[0]=-p' \
        --set 'server.extraArgs[1]=feature=+http2' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-p", "feature=+http2"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'feature=+http2' ]
}

@test "${kind}/extraArgs: can be configured as string" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraArgs=-p feature=+http2' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-p", "feature=+http2"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'feature=+http2' ]
}

@test "${kind}/extraArgs: list items are passed as single string arguments" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.extraArgs=["-t", 600, "-p", true, "-p", "cc_command=exec cc -fpic -shared -o %o %s"]' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") | .command[-6:]' |
            tee -a /dev/stderr)
    [ "${actual}" == '["-t","600","-p","true","-p","cc_command=exec cc -fpic -shared -o %o %s"]' ]
}

@test "${kind}/extraArgs: can be configured with extraListens" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraArgs[0]=-p' \
        --set 'server.extraArgs[1]=feature=+http2' \
        --set 'server.extraListens[0].name=proxy' \
        --set 'server.extraListens[0].port=8088' \
        --set 'server.extraListens[0].proto=PROXY' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-p", "feature=+http2"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'feature=+http2' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-a", "proxy=:8088,PROXY"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'proxy=:8088,PROXY' ]
}

@test "${kind}/extraArgs: can be configured as string with extraListens" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraArgs=-p feature=+http2' \
        --set 'server.extraListens[0].name=proxy' \
        --set 'server.extraListens[0].port=8088' \
        --set 'server.extraListens[0].proto=PROXY' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-p", "feature=+http2"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'feature=+http2' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-a", "proxy=:8088,PROXY"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'proxy=:8088,PROXY' ]
}

@test "${kind}/parameters: can be configured" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.parameters.backendIdleTimeout=60" \
        --set "server.parameters.feature[0]=+http2" \
        --set "server.parameters.feature[1]=+validate_headers" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-p", "feature=+http2,+validate_headers"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'feature=+http2,+validate_headers' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-p", "backend_idle_timeout=60"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'backend_idle_timeout=60' ]
}

@test "${kind}/extraContainers: can be configured" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraContainers[0].name=varnish-hello' \
        --set 'server.extraContainers[0].image=alpine:latest' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "varnish-hello")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"image":"alpine:latest","name":"varnish-hello"}' ]
}

@test "${kind}/extraContainers: can be configured as templated string" {
    cd "$(chart_dir)"

    local extraContainers="
- name: {{ .Release.Name }}-hello
  image: alpine:latest"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.extraContainers=${extraContainers}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "release-name-hello")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"name":"release-name-hello","image":"alpine:latest"}' ]
}

@test "${kind}/extraVolumeMounts: can be configured" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraVolumeMounts[0].name=varnish-data' \
        --set 'server.extraVolumeMounts[0].mountPath=/var/data' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .volumeMounts[]? | select(.name == "varnish-data")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"mountPath":"/var/data","name":"varnish-data"}' ]
}

@test "${kind}/extraVolumeMounts: can be configured as templated string" {
    cd "$(chart_dir)"

    local extraVolumeMounts="
- name: {{ .Release.Name }}-data
  mountPath: /var/data"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.extraVolumeMounts=${extraVolumeMounts}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .volumeMounts[]? | select(.name == "release-name-data")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"name":"release-name-data","mountPath":"/var/data"}' ]
}

@test "${kind}/extraVolumes: can be configured" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraVolumes[0].name=varnish-data' \
        --set 'server.extraVolumes[0].hostPath.path=/data/varnish' \
        --set 'server.extraVolumes[0].hostPath.type=directory' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.volumes[]? | select(.name == "varnish-data")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"hostPath":{"path":"/data/varnish","type":"directory"},"name":"varnish-data"}' ]
}

@test "${kind}/extraVolumes: can be configured as templated string" {
    cd "$(chart_dir)"

    local extraVolumes="
- name: {{ .Release.Name }}-data
  hostPath:
    path: /data/varnish
    type: directory"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.extraVolumes=${extraVolumes}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.volumes[]? | select(.name == "release-name-data")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"name":"release-name-data","hostPath":{"path":"/data/varnish","type":"directory"}}' ]
}

@test "${kind}/secret: no Secret, volume, mount or checksum for the varnishd secret" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r 'select(.kind == "Secret") | .metadata.name' |
        tee -a /dev/stderr)
    [ "${actual}" == '' ]

    local actual=$(echo "$object" |
        grep \
            -e '/etc/varnish/secret' \
            -e 'config-secret' \
            -e 'checksum/release-name-secret' || true)
    [ "${actual}" == '' ]
}

# Values files written for older charts still set these keys: they must not
# break the render, and they must not change it either.
@test "${kind}/secret: server.secret, secretFrom and secretFile are ignored" {
    cd "$(chart_dir)"

    local expected=$(helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        . 2>/dev/null || render_failed)
    [ -n "${expected}" ]

    local v
    for v in \
        'server.secret=hello-varnish' \
        'server.secretFrom.name=external-secret,server.secretFrom.key=varnish-password' \
        'server.secretFrom.name=external-secret' \
        'server.secret=x,server.secretFrom.name=external-secret,server.secretFrom.key=k' \
        'server.secretFile=files/secret'; do
        echo "# ${v}" >&2
        run --separate-stderr helm template \
            --set "server.kind=${kind}" \
            --set "${v}" \
            --namespace default \
            .
        [ "$status" -eq 0 ]
        [ "$output" == "$expected" ]
    done
}

@test "${kind}/vcl: use the bundled vcl by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-vcl"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'null' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-shared")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-shared","emptyDir":{"medium":"Memory"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-f", "/etc/varnish/default.vcl"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/etc/varnish/default.vcl' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-shared")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-shared","mountPath":"/etc/varnish/shared"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '' ]
}

@test "${kind}/vcl: can be configured" {
    cd "$(chart_dir)"

    local vclConfig='
vcl 4.1;

backend {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local expectedVclConfig='
vcl 4.1

backend release-name {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.vclConfig=${vclConfig}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-vcl"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'e71c17a8bb11a3944b9029906deac70c7f3643ceec87cb1e8a304b7b8c92138d' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-shared")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-shared","emptyDir":{"medium":"Memory"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl","configMap":{"name":"release-name-'"${chart}"'-vcl"}}' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-f", "/etc/varnish/default.vcl"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/etc/varnish/default.vcl' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-shared")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-shared","mountPath":"/etc/varnish/shared"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl","mountPath":"/etc/varnish/default.vcl","subPath":"default.vcl"}' ]
}

@test "${kind}/vcl: can be configured via vclConfigs" {
    cd "$(chart_dir)"

    local vclConfig='
vcl 4.1;

backend {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local expectedVclConfig='
vcl 4.1

backend release-name {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.vclConfig=" \
        --set 'server.vclConfigs.default\.vcl='"${vclConfig}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-vcl"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'e71c17a8bb11a3944b9029906deac70c7f3643ceec87cb1e8a304b7b8c92138d' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-shared")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-shared","emptyDir":{"medium":"Memory"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl","configMap":{"name":"release-name-'"${chart}"'-vcl"}}' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-f", "/etc/varnish/default.vcl"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/etc/varnish/default.vcl' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-shared")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-shared","mountPath":"/etc/varnish/shared"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl","mountPath":"/etc/varnish/default.vcl","subPath":"default.vcl"}' ]
}

@test "${kind}/vcl: can be configured via vclConfigs with extra vcls" {
    cd "$(chart_dir)"

    local vclConfig='
vcl 4.1;

backend {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local extraVclConfig='
vcl 4.1;

default {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8000";
}'

    local expectedVclConfig='
vcl 4.1

backend release-name {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local expectedExtraVclConfig='
vcl 4.1

backend release-name {
  .host = "127.0.0.1";
  .port = "8000";
}'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.vclConfig=${vclConfig}" \
        --set 'server.vclConfigs.main\.vcl='"${extraVclConfig}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-vcl"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'e71c17a8bb11a3944b9029906deac70c7f3643ceec87cb1e8a304b7b8c92138d' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-vcl-main-vcl"' |
            tee -a /dev/stderr)
    [ "${actual}" = '11060980fc16de8bee3d626bfa600a13ab5db83471fd93fe60e15437f2d568b5' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-shared")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-shared","emptyDir":{"medium":"Memory"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl","configMap":{"name":"release-name-'"${chart}"'-vcl"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-vcl-main-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl-main-vcl","configMap":{"name":"release-name-'"${chart}"'-vcl-main-vcl"}}' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-f", "/etc/varnish/default.vcl"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/etc/varnish/default.vcl' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-shared")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-shared","mountPath":"/etc/varnish/shared"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl","mountPath":"/etc/varnish/default.vcl","subPath":"default.vcl"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl-main-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl-main-vcl","mountPath":"/etc/varnish/main.vcl","subPath":"main.vcl"}' ]
}

@test "${kind}/vcl: can be configured via vclConfigs with extra vcls with default.vcl" {
    cd "$(chart_dir)"

    local vclConfig='
vcl 4.1;

backend {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local extraVclConfig='
vcl 4.1;

default {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8000";
}'

    local expectedVclConfig='
vcl 4.1

backend release-name {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local expectedExtraVclConfig='
vcl 4.1

backend release-name {
  .host = "127.0.0.1";
  .port = "8000";
}'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.vclConfig=" \
        --set 'server.vclConfigs.default\.vcl='"${vclConfig}" \
        --set 'server.vclConfigs.main\.vcl='"${extraVclConfig}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-vcl"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'e71c17a8bb11a3944b9029906deac70c7f3643ceec87cb1e8a304b7b8c92138d' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-vcl-main-vcl"' |
            tee -a /dev/stderr)
    [ "${actual}" = '11060980fc16de8bee3d626bfa600a13ab5db83471fd93fe60e15437f2d568b5' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-shared")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-shared","emptyDir":{"medium":"Memory"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl","configMap":{"name":"release-name-'"${chart}"'-vcl"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-vcl-main-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl-main-vcl","configMap":{"name":"release-name-'"${chart}"'-vcl-main-vcl"}}' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-f", "/etc/varnish/default.vcl"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/etc/varnish/default.vcl' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-shared")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-shared","mountPath":"/etc/varnish/shared"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl","mountPath":"/etc/varnish/default.vcl","subPath":"default.vcl"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl-main-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl-main-vcl","mountPath":"/etc/varnish/main.vcl","subPath":"main.vcl"}' ]
}

@test "${kind}/vcl: can be configured via vclConfigs with extra vcls with alternative names" {
    cd "$(chart_dir)"

    local vclConfig='
vcl 4.1;

backend {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local extraVclConfig='
vcl 4.1;

default {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8000";
}'

    local expectedVclConfig='
vcl 4.1

backend release-name {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local expectedExtraVclConfig='
vcl 4.1

backend release-name {
  .host = "127.0.0.1";
  .port = "8000";
}'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.vclConfig=" \
        --set 'server.vclConfigPath=/etc/varnish/varnish.vcl' \
        --set 'server.vclConfigs.varnish\.vcl='"${vclConfig}" \
        --set 'server.vclConfigs.main\.vcl='"${extraVclConfig}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-vcl"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'e71c17a8bb11a3944b9029906deac70c7f3643ceec87cb1e8a304b7b8c92138d' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-vcl-main-vcl"' |
            tee -a /dev/stderr)
    [ "${actual}" = '11060980fc16de8bee3d626bfa600a13ab5db83471fd93fe60e15437f2d568b5' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-shared")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-shared","emptyDir":{"medium":"Memory"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl","configMap":{"name":"release-name-'"${chart}"'-vcl"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-vcl-main-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl-main-vcl","configMap":{"name":"release-name-'"${chart}"'-vcl-main-vcl"}}' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-f", "/etc/varnish/varnish.vcl"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/etc/varnish/varnish.vcl' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-shared")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-shared","mountPath":"/etc/varnish/shared"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl","mountPath":"/etc/varnish/varnish.vcl","subPath":"varnish.vcl"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl-main-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-vcl-main-vcl","mountPath":"/etc/varnish/main.vcl","subPath":"main.vcl"}' ]
}

@test "${kind}/vcl: cannot be configured with both vclConfig and vclConfigs using default.vcl" {
    cd "$(chart_dir)"

    local vclConfig='
vcl 4.1;

backend {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local expectedVclConfig='
vcl 4.1

backend release-name {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.vclConfig=${vclConfig}" \
        --set 'server.vclConfigs.default\.vcl='"${vclConfig}" \
        --namespace default \
        --show-only ${template} \
        . || true) 2>&1 |
        tee -a /dev/stderr)
    [[ "${actual}" == *"Cannot enable both 'server.vclConfigs.\"default.vcl\""* ]]
}

@test "${kind}/vcl: cannot be configured with both vclConfig and vclConfigs using alternative names" {
    cd "$(chart_dir)"

    local vclConfig='
vcl 4.1;

backend {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local expectedVclConfig='
vcl 4.1

backend release-name {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.vclConfig=${vclConfig}" \
        --set "server.vclConfigPath=/etc/varnish/varnish.vcl" \
        --set 'server.vclConfigs.varnish\.vcl='"${vclConfig}" \
        --namespace default \
        --show-only ${template} \
        . || true) 2>&1 |
        tee -a /dev/stderr)
    [[ "${actual}" == *"Cannot enable both 'server.vclConfigs.\"varnish.vcl\""* ]]
}

@test "${kind}/vcl: can be relocated" {
    cd "$(chart_dir)"

    local vclConfig='
vcl 4.1;

backend default {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.vclConfig=${vclConfig}" \
        --set "server.vclConfigPath=/etc/varnish/varnish.vcl" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-f", "/etc/varnish/varnish.vcl"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/etc/varnish/varnish.vcl' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-vcl","mountPath":"/etc/varnish/varnish.vcl","subPath":"varnish.vcl"}' ]

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.vclConfig=${vclConfig}" \
        --set "server.vclConfigPath=/etc/varnish/varnish.vcl" \
        --namespace default \
        --show-only templates/configmap-vcl.yaml \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" | yq -r -o=json -I=0 '.data' | tee -a /dev/stderr)
    [ "${actual}" == '{"varnish.vcl":"\nvcl 4.1;\n\nbackend default {\n  .host = \"127.0.0.1\";\n  .port = \"8080\";\n}\n"}' ]
}

@test "${kind}/vcl: can be relocated without vclConfig" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.vclConfigPath=/etc/varnish/varnish.vcl" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-f", "/etc/varnish/varnish.vcl"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/etc/varnish/varnish.vcl' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" == '' ]
}

@test "${kind}/vcl: can be relocated with extraVolumeMounts" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.vclConfigPath=/etc/varnish/varnish.vcl" \
        --set "server.extraVolumes[0].name=varnish-vcl-tenant1" \
        --set "server.extraVolumes[0].configMap.name=varnish-vcl-tenant1" \
        --set "server.extraVolumeMounts[0].name=varnish-vcl-tenant1" \
        --set "server.extraVolumeMounts[0].mountPath=/etc/varnish/tenant1.vcl" \
        --set "server.extraVolumeMounts[0].subpath=tenant1.vcl" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "varnish-vcl-tenant1")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"configMap":{"name":"varnish-vcl-tenant1"},"name":"varnish-vcl-tenant1"}' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-f", "/etc/varnish/varnish.vcl"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/etc/varnish/varnish.vcl' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "varnish-vcl-tenant1")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"mountPath":"/etc/varnish/tenant1.vcl","name":"varnish-vcl-tenant1","subpath":"tenant1.vcl"}' ]
}

@test "${kind}/cmdfile: can be configured" {
    cd "$(chart_dir)"

    local cmdfileConfig='
vcl.load vcl_tenant1 /etc/varnish/tenant1.vcl
vcl.label label_tenant1 vcl_tenant1
vcl.load vcl_main /etc/varnish/main.vcl
vcl.use vcl_main
'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.cmdfileConfig=${cmdfileConfig}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-cmdfile"' |
            tee -a /dev/stderr)
    [ "${actual}" = '624d35eb30614898dff2f0a0d0b877fb27f394debc7f8316605a9208ed5b1c6d' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-cmdfile")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-cmdfile","configMap":{"name":"release-name-'"${chart}"'-cmdfile"}}' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-I", "/etc/varnish/cmds.cli"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/etc/varnish/cmds.cli' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-cmdfile")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-cmdfile","mountPath":"/etc/varnish/cmds.cli","subPath":"cmds.cli"}' ]
}

@test "${kind}/cmdfile: can be relocated" {
    cd "$(chart_dir)"

    local cmdfileConfig='
vcl.load vcl_tenant1 /etc/varnish/tenant1.vcl
vcl.label label_tenant1 vcl_tenant1
vcl.load vcl_main /etc/varnish/main.vcl
vcl.use vcl_main
'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.cmdfileConfig=${cmdfileConfig}" \
        --set "server.cmdfileConfigPath=/etc/varnish/cmdfile" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-I", "/etc/varnish/cmdfile"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/etc/varnish/cmdfile' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-cmdfile")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-cmdfile","mountPath":"/etc/varnish/cmdfile","subPath":"cmds.cli"}' ]
}

@test "${kind}/cmdfile: cannot be configured with agent" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local cmdfileConfig='
vcl.load vcl_tenant1 /etc/varnish/tenant1.vcl
vcl.label label_tenant1 vcl_tenant1
vcl.load vcl_main /etc/varnish/main.vcl
vcl.use vcl_main
'

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.cmdfileConfig=${cmdfileConfig}" \
        --set "server.agent.enabled=true" \
        --namespace default \
        --show-only ${template} \
        . || true) 2>&1 |
        tee -a /dev/stderr)
    [[ "${actual}" == *"Cannot enable both cmdfile and agent"* ]]
}

@test "${kind}/image: can be configured" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.image.repository=docker-repo.local/varnish-software/varnish-plus' \
        --set 'server.image.tag=latest' \
        --set 'server.image.pullPolicy=Always' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.image' |
            tee -a /dev/stderr)
    [ "${actual}" == "docker-repo.local/varnish-software/varnish-plus:latest" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.imagePullPolicy' |
            tee -a /dev/stderr)
    [ "${actual}" == "Always" ]
}

@test "${kind}/startupProbe: not configured by default" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .startupProbe' | tee -a /dev/stderr)

    [ "${actual}" == 'null' ]
}

@test "${kind}/startupProbe: can be enabled" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.startupProbe.initialDelaySeconds=10' \
        --set 'server.startupProbe.periodSeconds=20' \
        --set 'server.startupProbe.timeoutSeconds=2' \
        --set 'server.startupProbe.successThreshold=2' \
        --set 'server.startupProbe.failureThreshold=6' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .startupProbe' | tee -a /dev/stderr)

    [ "${actual}" == '{"tcpSocket":{"port":6081},"failureThreshold":6,"initialDelaySeconds":10,"periodSeconds":20,"successThreshold":2,"timeoutSeconds":2}' ]
}

@test "${kind}/startupProbe: can be configured as httpGet" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.startupProbe.initialDelaySeconds=10' \
        --set 'server.startupProbe.periodSeconds=20' \
        --set 'server.startupProbe.timeoutSeconds=2' \
        --set 'server.startupProbe.successThreshold=2' \
        --set 'server.startupProbe.failureThreshold=6' \
        --set 'server.startupProbe.httpGet=' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .startupProbe' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/"},"failureThreshold":6,"initialDelaySeconds":10,"periodSeconds":20,"successThreshold":2,"timeoutSeconds":2}' ]
}

@test "${kind}/startupProbe: can be configured as httpGet with extra parameters" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.startupProbe.initialDelaySeconds=10' \
        --set 'server.startupProbe.periodSeconds=20' \
        --set 'server.startupProbe.timeoutSeconds=2' \
        --set 'server.startupProbe.successThreshold=2' \
        --set 'server.startupProbe.failureThreshold=6' \
        --set 'server.startupProbe.httpGet.path=/healthz' \
        --set 'server.startupProbe.httpGet.httpHeaders[0].name=X-Health-Check' \
        --set 'server.startupProbe.httpGet.httpHeaders[0].value=1' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .startupProbe' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"httpHeaders":[{"name":"X-Health-Check","value":1}],"path":"/healthz"},"failureThreshold":6,"initialDelaySeconds":10,"periodSeconds":20,"successThreshold":2,"timeoutSeconds":2}' ]
}

@test "${kind}/startupProbe: cannot override port in httpGet" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.startupProbe.initialDelaySeconds=10' \
        --set 'server.startupProbe.periodSeconds=20' \
        --set 'server.startupProbe.timeoutSeconds=2' \
        --set 'server.startupProbe.successThreshold=2' \
        --set 'server.startupProbe.failureThreshold=6' \
        --set 'server.startupProbe.httpGet.port=0' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .startupProbe' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/"},"failureThreshold":6,"initialDelaySeconds":10,"periodSeconds":20,"successThreshold":2,"timeoutSeconds":2}' ]
}

@test "${kind}/readinessProbe: can be configured" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.readinessProbe.initialDelaySeconds=10' \
        --set 'server.readinessProbe.periodSeconds=20' \
        --set 'server.readinessProbe.timeoutSeconds=2' \
        --set 'server.readinessProbe.successThreshold=2' \
        --set 'server.readinessProbe.failureThreshold=6' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe' | tee -a /dev/stderr)

    [ "${actual}" == '{"tcpSocket":{"port":6081},"failureThreshold":6,"initialDelaySeconds":10,"periodSeconds":20,"successThreshold":2,"timeoutSeconds":2}' ]
}

@test "${kind}/readinessProbe: can be configured as httpGet" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.readinessProbe.initialDelaySeconds=10' \
        --set 'server.readinessProbe.periodSeconds=20' \
        --set 'server.readinessProbe.timeoutSeconds=2' \
        --set 'server.readinessProbe.successThreshold=2' \
        --set 'server.readinessProbe.failureThreshold=6' \
        --set 'server.readinessProbe.httpGet=' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/"},"failureThreshold":6,"initialDelaySeconds":10,"periodSeconds":20,"successThreshold":2,"timeoutSeconds":2}' ]
}

@test "${kind}/readinessProbe: can be configured as httpGet with extra parameters" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.readinessProbe.initialDelaySeconds=10' \
        --set 'server.readinessProbe.periodSeconds=20' \
        --set 'server.readinessProbe.timeoutSeconds=2' \
        --set 'server.readinessProbe.successThreshold=2' \
        --set 'server.readinessProbe.failureThreshold=6' \
        --set 'server.readinessProbe.httpGet.path=/healthz' \
        --set 'server.readinessProbe.httpGet.httpHeaders[0].name=X-Health-Check' \
        --set 'server.readinessProbe.httpGet.httpHeaders[0].value=1' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"httpHeaders":[{"name":"X-Health-Check","value":1}],"path":"/healthz"},"failureThreshold":6,"initialDelaySeconds":10,"periodSeconds":20,"successThreshold":2,"timeoutSeconds":2}' ]
}

@test "${kind}/readinessProbe: cannot override port in httpGet" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.readinessProbe.initialDelaySeconds=10' \
        --set 'server.readinessProbe.periodSeconds=20' \
        --set 'server.readinessProbe.timeoutSeconds=2' \
        --set 'server.readinessProbe.successThreshold=2' \
        --set 'server.readinessProbe.failureThreshold=6' \
        --set 'server.readinessProbe.httpGet.port=0' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/"},"failureThreshold":6,"initialDelaySeconds":10,"periodSeconds":20,"successThreshold":2,"timeoutSeconds":2}' ]
}

@test "${kind}/readinessProbe: can be disabled" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.readinessProbe=' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe' | tee -a /dev/stderr)

    [ "${actual}" == "null" ]
}

@test "${kind}/livenessProbe: can be configured" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.workDir=-' \
        --set 'server.livenessProbe.initialDelaySeconds=10' \
        --set 'server.livenessProbe.periodSeconds=20' \
        --set 'server.livenessProbe.timeoutSeconds=2' \
        --set 'server.livenessProbe.successThreshold=2' \
        --set 'server.livenessProbe.failureThreshold=6' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .livenessProbe' | tee -a /dev/stderr)

    [ "${actual}" == '{"exec":{"command":["/bin/sh","-c","exec varnishadm -n \"$VARNISH_WORKDIR\" ping"]},"failureThreshold":6,"initialDelaySeconds":10,"periodSeconds":20,"successThreshold":2,"timeoutSeconds":2}' ]
}

@test "${kind}/livenessProbe: default is varnishadm ping" {
    cd "$(chart_dir)"

    # server.workDir defaults to the Pod name in varnish-enterprise, and to
    # nothing in varnish-cache
    local expected='{"exec":{"command":["varnishadm","ping"]}}'
    if [ "${chart}" == "varnish-enterprise" ]; then
        expected='{"exec":{"command":["/bin/sh","-c","exec varnishadm -n \"$VARNISH_WORKDIR\" ping"]}}'
    fi

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .livenessProbe' | tee -a /dev/stderr)

    [ "${actual}" == "${expected%\}},\"failureThreshold\":7,\"initialDelaySeconds\":30,\"periodSeconds\":10,\"successThreshold\":1,\"timeoutSeconds\":5}" ]
}

@test "${kind}/livenessProbe: default uses the Pod name with server.workDir=-" {
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.workDir=-' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [ "${actual}" == '{"exec":{"command":["/bin/sh","-c","exec varnishadm -n \"$VARNISH_WORKDIR\" ping"]}}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe.timeoutSeconds' | tee -a /dev/stderr)
    [ "${actual}" == '5' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '[.env[] | select(.name == "VARNISH_WORKDIR")]' | tee -a /dev/stderr)
    [ "${actual}" == '[{"name":"VARNISH_WORKDIR","valueFrom":{"fieldRef":{"fieldPath":"metadata.name"}}}]' ]
}

@test "${kind}/livenessProbe: default uses the env var for a fixed server.workDir" {
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.workDir=foo' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [ "${actual}" == '{"exec":{"command":["/bin/sh","-c","exec varnishadm -n \"$VARNISH_WORKDIR\" ping"]}}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '[.env[] | select(.name == "VARNISH_WORKDIR")]' | tee -a /dev/stderr)
    [ "${actual}" == '[{"name":"VARNISH_WORKDIR","value":"foo"}]' ]
}

@test "${kind}/livenessProbe: default is a plain varnishadm ping without server.workDir" {
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.workDir=' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [ "${actual}" == '{"exec":{"command":["varnishadm","ping"]}}' ]
}

@test "${kind}/readinessProbe: default is tcpSocket on the HTTP port" {
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.readinessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [ "${actual}" == '{"tcpSocket":{"port":6081}}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.startupProbe' | tee -a /dev/stderr)
    [ "${actual}" == 'null' ]
}

@test "${kind}/startupProbe: default handler is tcpSocket on the HTTP port" {
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.startupProbe.periodSeconds=5' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.startupProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [ "${actual}" == '{"tcpSocket":{"port":6081}}' ]
}

@test "${kind}/livenessProbe: httpGet replaces the default exec" {
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.livenessProbe.httpGet.path=/health' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/health"}}' ]
}

@test "${kind}/livenessProbe: an empty tcpSocket gives the TCP check" {
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.livenessProbe.tcpSocket={}' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [ "${actual}" == '{"tcpSocket":{"port":6081}}' ]
}

@test "${kind}/livenessProbe: a user exec replaces the default exec" {
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set-string 'server.livenessProbe.exec.command[0]=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [ "${actual}" == '{"exec":{"command":["true"]}}' ]
}

@test "${kind}/livenessProbe: default stays tcpSocket with server.command" {
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.command[0]=/usr/sbin/varnishd' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [ "${actual}" == '{"tcpSocket":{"port":6081}}' ]
}

@test "${kind}/livenessProbe: default stays tcpSocket with -n in a server.extraArgs list" {
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.extraArgs=["-p","thread_pools=1","-n","/tmp/own"]' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [ "${actual}" == '{"tcpSocket":{"port":6081}}' ]
}

@test "${kind}/livenessProbe: default stays tcpSocket with a glued -n in a server.extraArgs list" {
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.extraArgs=["-n/tmp/own"]' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [ "${actual}" == '{"tcpSocket":{"port":6081}}' ]
}

@test "${kind}/livenessProbe: default stays tcpSocket with -n in a server.extraArgs string" {
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraArgs=-p thread_pools=1 -n /tmp/own' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [ "${actual}" == '{"tcpSocket":{"port":6081}}' ]
}

@test "${kind}/livenessProbe: default stays tcpSocket when server.extraArgs disables the CLI listener" {
    cd "$(chart_dir)"

    # varnishd -T none serves requests, and varnishadm has nothing to connect to.
    local args
    for args in '["-T","none"]' '["-Tnone"]' '"-p foo=bar -T none"'; do
        local container=$((helm template \
            --set "server.kind=${kind}" \
            --set-json 'server.admin.port=null' \
            --set-json "server.extraArgs=${args}" \
            --namespace default \
            --show-only ${template} \
            . || render_failed) | tee -a /dev/stderr |
            yq -r -o=json -I=0 '
                .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
                tee -a /dev/stderr)

        local actual=$(echo "$container" |
            yq -r -o=json -I=0 '.livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
        [ "${actual}" == '{"tcpSocket":{"port":6081}}' ]
    done

    # Another -T keeps the CLI listener, and varnishadm finds it through -n.
    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.extraArgs=["-T","127.0.0.1:7000"]' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe | has("exec")' | tee -a /dev/stderr)
    [ "${actual}" == "true" ]
}

@test "${kind}/livenessProbe: default stays varnishadm ping with server.extraArgs without -n" {
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.extraArgs=["-p","thread_pools=1","-i","name"]' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [[ "${actual}" == '{"exec":{"command":['*'ping'*']}}' ]]
}

@test "${kind}/livenessProbe: default stays varnishadm ping with a server.extraArgs string without -n" {
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.extraArgs=-p thread_pools=1 -i name' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [[ "${actual}" == '{"exec":{"command":['*'ping'*']}}' ]]
}

@test "${kind}/livenessProbe: a tcpSocket without a value gives the TCP check" {
    cd "$(chart_dir)"

    # how a values file written for 1.11.0 could ask for the TCP check
    local values="${BATS_TEST_TMPDIR}/values.yaml"
    printf 'server:\n  livenessProbe:\n    tcpSocket:\n' > "${values}"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        -f "${values}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.livenessProbe | pick(["exec","tcpSocket","httpGet"])' | tee -a /dev/stderr)
    [ "${actual}" == '{"tcpSocket":{"port":6081}}' ]
}

@test "${kind}/livenessProbe: the default outlasts a CLI command bound by cli_timeout" {
    cd "$(chart_dir)"

    # varnishadm ping is not answered while the manager runs another CLI
    # command, and the manager waits up to cli_timeout (60 seconds by default)
    # for the cache process. A command starting with a probe makes that probe
    # and the following ones fail: the last failure that restarts the container
    # must come after cli_timeout.
    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .livenessProbe | (.failureThreshold - 1) * .periodSeconds + .timeoutSeconds' |
            tee -a /dev/stderr)

    [ "${actual}" -gt 60 ]
}

@test "${kind}/livenessProbe: can be configured as httpGet" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.livenessProbe.initialDelaySeconds=10' \
        --set 'server.livenessProbe.periodSeconds=20' \
        --set 'server.livenessProbe.timeoutSeconds=2' \
        --set 'server.livenessProbe.successThreshold=2' \
        --set 'server.livenessProbe.failureThreshold=6' \
        --set 'server.livenessProbe.httpGet=' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .livenessProbe' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/"},"failureThreshold":6,"initialDelaySeconds":10,"periodSeconds":20,"successThreshold":2,"timeoutSeconds":2}' ]
}

@test "${kind}/livenessProbe: can be configured as httpGet with extra parameters" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.livenessProbe.initialDelaySeconds=10' \
        --set 'server.livenessProbe.periodSeconds=20' \
        --set 'server.livenessProbe.timeoutSeconds=2' \
        --set 'server.livenessProbe.successThreshold=2' \
        --set 'server.livenessProbe.failureThreshold=6' \
        --set 'server.livenessProbe.httpGet.path=/healthz' \
        --set 'server.livenessProbe.httpGet.httpHeaders[0].name=X-Health-Check' \
        --set 'server.livenessProbe.httpGet.httpHeaders[0].value=1' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .livenessProbe' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"httpHeaders":[{"name":"X-Health-Check","value":1}],"path":"/healthz"},"failureThreshold":6,"initialDelaySeconds":10,"periodSeconds":20,"successThreshold":2,"timeoutSeconds":2}' ]
}

@test "${kind}/livenessProbe: cannot override port in httpGet" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.livenessProbe.initialDelaySeconds=10' \
        --set 'server.livenessProbe.periodSeconds=20' \
        --set 'server.livenessProbe.timeoutSeconds=2' \
        --set 'server.livenessProbe.successThreshold=2' \
        --set 'server.livenessProbe.failureThreshold=6' \
        --set 'server.livenessProbe.httpGet.port=0' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .livenessProbe' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/"},"failureThreshold":6,"initialDelaySeconds":10,"periodSeconds":20,"successThreshold":2,"timeoutSeconds":2}' ]
}

@test "${kind}/livenessProbe: can be disabled" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.livenessProbe=' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .livenessProbe' | tee -a /dev/stderr)

    [ "${actual}" == "null" ]
}

@test "${kind}/readinessProbe: httpGet without a path keeps its other fields" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.readinessProbe.httpGet.scheme=HTTPS' \
        --set 'server.readinessProbe.httpGet.httpHeaders[0].name=Host' \
        --set 'server.readinessProbe.httpGet.httpHeaders[0].value=example.com' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe.httpGet' | tee -a /dev/stderr)

    [ "${actual}" == '{"port":6081,"httpHeaders":[{"name":"Host","value":"example.com"}],"path":"/","scheme":"HTTPS"}' ]
}

@test "${kind}/readinessProbe: fails with more than one handler" {
    cd "$(chart_dir)"

    run helm template \
        --set "server.kind=${kind}" \
        --set 'server.readinessProbe.tcpSocket.port=6081' \
        --set 'server.readinessProbe.httpGet.path=/health' \
        --namespace default \
        --show-only ${template} \
        .
    [ "$status" -ne 0 ]
    [[ "$output" == *"'server.readinessProbe' sets more than one handler (tcpSocket, httpGet): keep one and remove the others"* ]]

    run helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.readinessProbe={"exec":{"command":["true"]},"httpGet":{"path":"/healthz"}}' \
        --namespace default \
        --show-only ${template} \
        .
    [ "$status" -ne 0 ]
    [[ "$output" == *"sets more than one handler (exec, httpGet)"* ]]
}

@test "${kind}/livenessProbe: exec is rendered as given" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.livenessProbe={"exec":{"command":["varnishadm","ping"]},"periodSeconds":7}' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .livenessProbe | pick(["exec","tcpSocket","httpGet","periodSeconds"])' | tee -a /dev/stderr)

    [ "${actual}" == '{"exec":{"command":["varnishadm","ping"]},"periodSeconds":7}' ]
}

@test "${kind}/readinessProbe: grpc is rendered as given" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.readinessProbe.grpc.port=9000' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe | pick(["grpc","tcpSocket","httpGet"])' | tee -a /dev/stderr)

    [ "${actual}" == '{"grpc":{"port":9000}}' ]
}

@test "${kind}/http: can be disabled with exec probes" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.http.enabled=false' \
        --set 'server.service.enabled=false' \
        --set-json 'server.startupProbe={"exec":{"command":["varnishadm","ping"]}}' \
        --set-json 'server.readinessProbe={"exec":{"command":["varnishadm","ping"]}}' \
        --set-json 'server.livenessProbe={"exec":{"command":["varnishadm","ping"]}}' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            [.startupProbe, .readinessProbe, .livenessProbe] | map(pick(["exec","tcpSocket","httpGet"]))' | tee -a /dev/stderr)

    [ "${actual}" == '[{"exec":{"command":["varnishadm","ping"]}},{"exec":{"command":["varnishadm","ping"]}},{"exec":{"command":["varnishadm","ping"]}}]' ]
}

@test "${kind}/readinessProbe: a null httpGet from a later values file keeps httpGet with the default path" {
    cd "$(chart_dir)"

    local base="${BATS_TEST_TMPDIR}/base.yaml"
    local overlay="${BATS_TEST_TMPDIR}/overlay.yaml"
    printf 'server:\n  readinessProbe:\n    httpGet:\n      path: /health\n' > "${base}"
    printf 'server:\n  readinessProbe:\n    httpGet: null\n' > "${overlay}"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        -f "${base}" \
        -f "${overlay}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe | pick(["tcpSocket","httpGet"])' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/"}}' ]
}

@test "${kind}/readinessProbe: a null tcpSocket is unset" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.readinessProbe={"tcpSocket":null,"httpGet":{"path":"/healthz"}}' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe | pick(["tcpSocket","httpGet"])' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/healthz"}}' ]
}

@test "${kind}/livenessProbe: a null exec gives the default probe" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.workDir=-' \
        --set-json 'server.livenessProbe={"exec":null}' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .livenessProbe | pick(["exec","tcpSocket"])' | tee -a /dev/stderr)

    [ "${actual}" == '{"exec":{"command":["/bin/sh","-c","exec varnishadm -n \"$VARNISH_WORKDIR\" ping"]}}' ]
}

@test "${kind}/readinessProbe: a null httpGet next to another handler fails" {
    cd "$(chart_dir)"

    run helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.readinessProbe={"exec":{"command":["true"]},"httpGet":null}' \
        --namespace default \
        --show-only ${template} \
        .
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"'server.readinessProbe' sets more than one handler (exec, httpGet): keep one and remove the others"* ]]
}

@test "${kind}/startupProbe: an empty httpGet map enables httpGet" {
    cd "$(chart_dir)"

    local values="${BATS_TEST_TMPDIR}/values.yaml"
    printf 'server:\n  startupProbe:\n    httpGet: {}\n' > "${values}"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        -f "${values}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .startupProbe' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/"}}' ]
}

@test "${kind}/readinessProbe: a bare httpGet key enables httpGet" {
    cd "$(chart_dir)"

    local values="${BATS_TEST_TMPDIR}/values.yaml"
    printf 'server:\n  readinessProbe:\n    httpGet:\n' > "${values}"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        -f "${values}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe | pick(["tcpSocket","httpGet"])' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/"}}' ]
}

@test "${kind}/livenessProbe: a null httpGet from --set-json enables httpGet" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.livenessProbe.httpGet=null' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .livenessProbe | pick(["tcpSocket","httpGet"])' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/"}}' ]
}

@test "${kind}/startupProbe: a bare httpGet key alone enables httpGet" {
    cd "$(chart_dir)"

    local values="${BATS_TEST_TMPDIR}/values.yaml"
    printf 'server:\n  startupProbe:\n    httpGet:\n' > "${values}"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        -f "${values}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .startupProbe' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/"}}' ]
}

@test "${kind}/startupProbe: with only null exec, grpc and tcpSocket there is no probe" {
    cd "$(chart_dir)"

    local values="${BATS_TEST_TMPDIR}/values.yaml"
    printf 'server:\n  startupProbe:\n    tcpSocket:\n    exec: null\n    grpc: ~\n' > "${values}"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        -f "${values}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            has("startupProbe")' | tee -a /dev/stderr)

    [ "${actual}" == 'false' ]
}

@test "${kind}/readinessProbe: a handler set to true is counted and rendered" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.readinessProbe.httpGet=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .readinessProbe | pick(["tcpSocket","httpGet"])' | tee -a /dev/stderr)

    [ "${actual}" == '{"httpGet":{"port":6081,"path":"/"}}' ]
}

@test "${kind}/readinessProbe: a handler set to false still counts as a handler" {
    cd "$(chart_dir)"

    run helm template \
        --set "server.kind=${kind}" \
        --set 'server.readinessProbe.tcpSocket=false' \
        --set 'server.readinessProbe.httpGet.path=/h' \
        --namespace default \
        --show-only ${template} \
        .
    [ "${status}" -ne 0 ]
    [[ "${output}" == *"'server.readinessProbe' sets more than one handler (tcpSocket, httpGet): keep one and remove the others"* ]]
}

@test "${kind}/resources: inherits resources from global and server" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'global.resources.limits.cpu=100m' \
        --set 'global.resources.requests.cpu=100m' \
        --set 'server.resources.limits.cpu=500m' \
        --set 'server.resources.limits.memory=512Mi' \
        --set 'server.resources.requests.memory=128Mi' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == '{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"100m","memory":"128Mi"}}' ]
}

@test "${kind}/resources: inherits resources from global and server with global as a templated string" {
    cd "$(chart_dir)"

    local resources="
limits:
  cpu: 500m
  memory: 512Mi
requests:
  memory: 128Mi
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'global.resources.limits.cpu=100m' \
        --set 'global.resources.requests.cpu=100m' \
        --set "server.resources=${resources}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == '{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"100m","memory":"128Mi"}}' ]
}

@test "${kind}/resources: inherits resources from global and server with server as a templated string" {
    cd "$(chart_dir)"

    local resources="
limits:
  cpu: 100m
requests:
  cpu: 100m
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set "global.resources=${resources}" \
        --set 'server.resources.limits.cpu=500m' \
        --set 'server.resources.limits.memory=512Mi' \
        --set 'server.resources.requests.memory=128Mi' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == '{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"100m","memory":"128Mi"}}' ]
}

@test "${kind}/resources: inherits resources from global and server with both as a templated string" {
    cd "$(chart_dir)"

    local globalResources="
limits:
  cpu: 100m
requests:
  cpu: 100m
"

    local resources="
limits:
  cpu: 500m
  memory: 512Mi
requests:
  memory: 128Mi
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set "global.resources=${globalResources}" \
        --set "server.resources=${resources}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == '{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"100m","memory":"128Mi"}}' ]
}

@test "${kind}/resources: secret init container inherits server resources" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'global.resources.limits.cpu=100m' \
        --set 'global.resources.requests.cpu=100m' \
        --set 'server.resources.limits.cpu=500m' \
        --set 'server.resources.limits.memory=512Mi' \
        --set 'server.resources.requests.memory=128Mi' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "'"${chart}"'-secret") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == '{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"100m","memory":"128Mi"}}' ]
}

@test "${kind}/resources: not configured by default" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == 'null' ]
}

@test "${kind}/nodeSelector: can be configured" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.nodeSelector.tier=edge' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.nodeSelector' | tee -a /dev/stderr)

    [ "${actual}" == '{"tier":"edge"}' ]
}

@test "${kind}/nodeSelector: can be as templated string" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.nodeSelector=tier: {{ .Release.Name }}-edge' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.nodeSelector' | tee -a /dev/stderr)

    [ "${actual}" == '{"tier":"release-name-edge"}' ]
}

@test "${kind}/nodeSelector: not configured by default" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.nodeSelector' | tee -a /dev/stderr)

    [ "${actual}" == 'null' ]
}

@test "${kind}/tolerations: can be configured" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.tolerations[0].key=far-network-disk' \
        --set 'server.tolerations[0].operator=Exists' \
        --set 'server.tolerations[0].effect=NoSchedule' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.tolerations' | tee -a /dev/stderr)

    [ "${actual}" == '[{"effect":"NoSchedule","key":"far-network-disk","operator":"Exists"}]' ]
}

@test "${kind}/tolerations: can be configured as templated string" {
    cd "$(chart_dir)"

    local tolerations='
- key: ban-{{ .Release.Name }}
  operator: Exists
  effect: NoSchedule
'

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.tolerations=${tolerations}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.tolerations' | tee -a /dev/stderr)

    [ "${actual}" == '[{"key":"ban-release-name","operator":"Exists","effect":"NoSchedule"}]' ]
}

@test "${kind}/tolerations: not configured by default" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.tolerations' | tee -a /dev/stderr)

    [ "${actual}" == 'null' ]
}

@test "${kind}/topologySpreadConstraints: can be configured" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.topologySpreadConstraints[0].maxSkew=1' \
        --set 'server.topologySpreadConstraints[0].topologyKey=topology.kubernetes.io/zone' \
        --set 'server.topologySpreadConstraints[0].whenUnsatisfiable=DoNotSchedule' \
        --set 'server.topologySpreadConstraints[0].labelSelector.matchLabels.tier=edge' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.topologySpreadConstraints' | tee -a /dev/stderr)

    [ "${actual}" == '[{"labelSelector":{"matchLabels":{"tier":"edge"}},"maxSkew":1,"topologyKey":"topology.kubernetes.io/zone","whenUnsatisfiable":"DoNotSchedule"}]' ]
}

@test "${kind}/topologySpreadConstraints: selects the release's pods by default" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.topologySpreadConstraints[0].maxSkew=1' \
        --set 'server.topologySpreadConstraints[0].topologyKey=topology.kubernetes.io/zone' \
        --set 'server.topologySpreadConstraints[0].whenUnsatisfiable=DoNotSchedule' \
        --set 'server.topologySpreadConstraints[1].maxSkew=2' \
        --set 'server.topologySpreadConstraints[1].topologyKey=kubernetes.io/hostname' \
        --set 'server.topologySpreadConstraints[1].whenUnsatisfiable=ScheduleAnyway' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '[.spec.template.spec.topologySpreadConstraints[].labelSelector]' | tee -a /dev/stderr)

    [ "${actual}" == '[{"matchLabels":{"app.kubernetes.io/instance":"release-name","app.kubernetes.io/name":"'"${chart}"'"}},{"matchLabels":{"app.kubernetes.io/instance":"release-name","app.kubernetes.io/name":"'"${chart}"'"}}]' ]
}

@test "${kind}/topologySpreadConstraints: defaults a null labelSelector to the release's pods" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.topologySpreadConstraints=[{"maxSkew":1,"topologyKey":"topology.kubernetes.io/zone","whenUnsatisfiable":"DoNotSchedule","labelSelector":null}]' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '[.spec.template.spec.topologySpreadConstraints[].labelSelector]' | tee -a /dev/stderr)

    [ "${actual}" == '[{"matchLabels":{"app.kubernetes.io/instance":"release-name","app.kubernetes.io/name":"'"${chart}"'"}}]' ]
}

@test "${kind}/topologySpreadConstraints: can be configured as templated string" {
    cd "$(chart_dir)"

    local topologySpreadConstraints='
- maxSkew: 1
  topologyKey: topology.kubernetes.io/zone
  whenUnsatisfiable: DoNotSchedule
  labelSelector:
    matchLabels:
      tier: {{ .Release.Name }}-edge
- maxSkew: 1
  topologyKey: kubernetes.io/hostname
  whenUnsatisfiable: ScheduleAnyway
'

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.topologySpreadConstraints=${topologySpreadConstraints}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.topologySpreadConstraints' | tee -a /dev/stderr)

    [ "${actual}" == '[{"labelSelector":{"matchLabels":{"tier":"release-name-edge"}},"maxSkew":1,"topologyKey":"topology.kubernetes.io/zone","whenUnsatisfiable":"DoNotSchedule"},{"labelSelector":{"matchLabels":{"app.kubernetes.io/instance":"release-name","app.kubernetes.io/name":"'"${chart}"'"}},"maxSkew":1,"topologyKey":"kubernetes.io/hostname","whenUnsatisfiable":"ScheduleAnyway"}]' ]
}

@test "${kind}/topologySpreadConstraints: not configured when the templated string renders empty" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.topologySpreadConstraints="{{- if .Values.server.hostNetwork }}- maxSkew: 1{{- end }}"' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec | has("topologySpreadConstraints")' | tee -a /dev/stderr)

    [ "${actual}" == 'false' ]
}

@test "${kind}/topologySpreadConstraints: not configured by default" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.topologySpreadConstraints' | tee -a /dev/stderr)

    [ "${actual}" == 'null' ]
}

@test "${kind}/topologySpreadConstraints: fails on a templated string that is not valid YAML" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.topologySpreadConstraints=- maxSkew: [' \
        --namespace default \
        --show-only ${template} \
        . || true) 2>&1 |
        tee -a /dev/stderr)

    [[ "${actual}" == *"'server.topologySpreadConstraints' entries must be objects, got: error converting YAML to JSON"* ]]
}

@test "${kind}/topologySpreadConstraints: fails on a map instead of a list" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.topologySpreadConstraints={"maxSkew":1}' \
        --namespace default \
        --show-only ${template} \
        . || true) 2>&1 |
        tee -a /dev/stderr)

    [[ "${actual}" == *"'server.topologySpreadConstraints' must be a list"* ]]
}

@test "${kind}/topologySpreadConstraints: fails on a null entry" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set-json 'server.topologySpreadConstraints=[null]' \
        --namespace default \
        --show-only ${template} \
        . || true) 2>&1 |
        tee -a /dev/stderr)

    [[ "${actual}" == *"'server.topologySpreadConstraints' entries must be objects, got: <nil>"* ]]
}

@test "${kind}/affinity: default is a preferred anti-affinity" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.affinity' | tee -a /dev/stderr)

    [ "${actual}" == '{"podAntiAffinity":{"preferredDuringSchedulingIgnoredDuringExecution":[{"weight":100,"podAffinityTerm":{"labelSelector":{"matchLabels":{"app.kubernetes.io/name":"'"${chart}"'","app.kubernetes.io/instance":"release-name"}},"topologyKey":"kubernetes.io/hostname"}}]}}' ]
}

@test "${kind}/affinity: empty string disables it" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.affinity=' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.spec.template.spec | has("affinity")' | tee -a /dev/stderr)

    [ "${actual}" == "false" ]
}

@test "${kind}/affinity: can be configured" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.affinity.podAntiAffinity.requiredDuringSchedulingIgnoredDuringExecution[0].labelSelector.matchLabels.foo=bar' \
        --set 'server.affinity.podAntiAffinity.requiredDuringSchedulingIgnoredDuringExecution[0].topologyKey=kubernetes.io/hostname' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.affinity' | tee -a /dev/stderr)

    [ "${actual}" == '{"podAntiAffinity":{"requiredDuringSchedulingIgnoredDuringExecution":[{"labelSelector":{"matchLabels":{"foo":"bar"}},"topologyKey":"kubernetes.io/hostname"}]}}' ]
}

@test "${kind}/affinity: a user-provided required block is rendered as given" {
    cd "$(chart_dir)"

    local affinity='
podAntiAffinity:
  requiredDuringSchedulingIgnoredDuringExecution:
    - labelSelector:
        matchLabels:
          app.kubernetes.io/name: {{ include "'"${chart}"'.name" . }}
          app.kubernetes.io/instance: {{ .Release.Name }}
      topologyKey: kubernetes.io/hostname
'

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.affinity=${affinity}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '.spec.template.spec.affinity' | tee -a /dev/stderr)

    [ "${actual}" == '{"podAntiAffinity":{"requiredDuringSchedulingIgnoredDuringExecution":[{"labelSelector":{"matchLabels":{"app.kubernetes.io/name":"'"${chart}"'","app.kubernetes.io/instance":"release-name"}},"topologyKey":"kubernetes.io/hostname"}]}}' ]
}

@test "${kind}/mse/memoryTarget: can be configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.mse.memoryTarget=80%' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .command[] | select(match("memory_target")) | split("=")[1]' |
            tee -a /dev/stderr)

    [ "${actual}" == "80%" ]
}

@test "${kind}/mse/memoryTarget: not configured by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .command[] | select(match("memory_target")) | split("=")[1]' |
            tee -a /dev/stderr)

    [ "${actual}" == "" ]
}

@test "${kind}/mse/config: can be configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local mseConfig='
env: {
  id = "env";
  memcache_size = "auto";
  books = ( {
    id = "book1";
    directory = "{{ .Values.server.mse.persistence.mountPath }}/book1";
    database_size = "1G";
    stores = ( {
      id = "store";
      filename = "{{ .Values.server.mse.persistence.mountPath }}/store1.dat";
      size = "9G";
    } );
  } );
};'

    local expectedMseConfig='
env: {
  id = "env";
  memcache_size = "auto";
  books = ( {
    id = "book1";
    directory = "var/lib/mse/book1";
    database_size = "1G";
    stores = ( {
      id = "store";
      filename = "/var/lib/mse/store1.dat";
      size = "9G";
    } );
  } );
};'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.mse.config=${mseConfig}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-mse"' |
            tee -a /dev/stderr)
    [ "${actual}" = '743d1704f0c1d9c5dcbadb6ecf463947ef37f1e8c3db0e58ac150ecd5a1a74a8' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-mse")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-mse","configMap":{"name":"release-name-'"${chart}"'-mse"}}' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[ index("-s") + 1 ] | split(",")[1]' |
            tee -a /dev/stderr)
    [ "${actual}" == "/etc/varnish/mse.conf" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-mse")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-mse","mountPath":"/etc/varnish/mse.conf","subPath":"mse.conf"}' ]
}

@test "${kind}/mse/config: not configured by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-mse"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'null' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-mse")' |
            tee -a /dev/stderr)
    [ "${actual}" = '' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[ index("-s") + 1 ] | split(",")[1]' |
            tee -a /dev/stderr)
    [ "${actual}" == "null" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-mse")' |
            tee -a /dev/stderr)
    [ "${actual}" == '' ]
}

@test "${kind}/mse/config: cannot be disabled" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.mse.enabled=false' \
        --namespace default \
        --show-only ${template} \
        . || true) 2>&1 |
        tee -a /dev/stderr)

    [[ "${actual}" == *"Either MSE or MSE4 must be enabled: 'server.mse.enabled' or 'server.mse4.enabled'"* ]]
}

@test "${kind}/mse/config: can be disabled when mse4 is enabled" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.mse.enabled=false' \
        --set 'server.mse4.enabled=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
             .command' |
            jq -r -c '.[ index("-s") + 1 ] | split(",")[0]' |
            tee -a /dev/stderr)

    [ "${actual}" == "mse4" ]
}

@test "${kind}/mse4/config: can be enabled" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.mse4.enabled=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
             .command' |
            jq -r -c '.[ index("-s") + 1 ] | split(",")[0]' |
            tee -a /dev/stderr)

    [ "${actual}" == "mse4" ]
}

@test "${kind}/mse4/config: cannot be enabled when mse is enabled" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.mse.enabled=true' \
        --set 'server.mse4.enabled=true' \
        --namespace default \
        --show-only ${template} \
        . || true) 2>&1 |
        tee -a /dev/stderr)

    [[ "${actual}" == *"Only one of MSE or MSE4 can be enabled at the same time: 'server.mse.enabled' or 'server.mse4.enabled'"* ]]
}

@test "${kind}/mse4/memoryTarget: can be configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.mse4.enabled=true' \
        --set 'server.mse4.memoryTarget=80%' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .command[] | select(match("memory_target")) | split("=")[1]' |
            tee -a /dev/stderr)

    [ "${actual}" == "80%" ]
}

@test "${kind}/mse4/memoryTarget: not configured by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.mse4.enabled=true' \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .command[] | select(match("memory_target")) | split("=")[1]' |
            tee -a /dev/stderr)

    [ "${actual}" == "" ]
}

@test "${kind}/mse4/config: can be configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local mse4Config='
env: {
  books = ( {
    id = "book";
    filename = "{{ .Values.server.mse4.persistence.mountPath }}/book";
    size = "1G";
    stores = ( {
      id = "store";
      filename = "{{ .Values.server.mse4.persistence.mountPath }}/store";
      size = "9G";
    } );
  } );
};'

    local expectedMse4Config='
env: {
  books = ( {
    id = "book";
    filename = "var/lib/mse4/book";
    database_size = "1G";
    stores = ( {
      id = "store";
      filename = "/var/lib/mse4/store";
      size = "9G";
    } );
  } );
};'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.mse4.enabled=true' \
        --set "server.mse4.config=${mse4Config}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-mse4"' |
            tee -a /dev/stderr)
    [ "${actual}" = '4b7c702a1f2833fe90663595430b607bed979cacf9d523adb8ce2180f06f4102' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-mse4")' |
            tee -a /dev/stderr)
    [ "${actual}" = '{"name":"release-name-config-mse4","configMap":{"name":"release-name-'"${chart}"'-mse4"}}' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[ index("-s") + 1 ] | split(",")[1]' |
            tee -a /dev/stderr)
    [ "${actual}" == "/etc/varnish/mse4.conf" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-mse4")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-mse4","mountPath":"/etc/varnish/mse4.conf","subPath":"mse4.conf"}' ]
}

@test "${kind}/mse4/config: not configured by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.mse4.enabled=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-mse4"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'null' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "release-name-config-mse4")' |
            tee -a /dev/stderr)
    [ "${actual}" = '' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[ index("-s") + 1 ] | split(",")[1]' |
            tee -a /dev/stderr)
    [ "${actual}" == "null" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-mse4")' |
            tee -a /dev/stderr)
    [ "${actual}" == '' ]
}

@test "${kind}/delayedHaltSeconds: not enabled by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" | yq -r -o=json -I=0 '.lifecycle' | tee -a /dev/stderr)
    [ "${actual}" == "null" ]
}

@test "${kind}/delayedHaltSeconds: can be enabled" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.delayedHaltSeconds=120" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" | yq -r -o=json -I=0 '.lifecycle' | tee -a /dev/stderr)
    [ "${actual}" == '{"preStop":{"exec":{"command":["/bin/sleep","120"]}}}' ]
}

@test "${kind}/delayedHaltSeconds: takes priority over delayedShutdown" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.delayedHaltSeconds=120" \
        --set "server.delayedShutdown.method=sleep" \
        --set "server.delayedShutdown.sleep.seconds=90" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" | yq -r -o=json -I=0 '.lifecycle' | tee -a /dev/stderr)
    [ "${actual}" == '{"preStop":{"exec":{"command":["/bin/sleep","120"]}}}' ]
}

@test "${kind}/delayedShutdown: not enabled by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" | yq -r -o=json -I=0 '.lifecycle' | tee -a /dev/stderr)
    [ "${actual}" == "null" ]
}

@test "${kind}/delayedShutdown: can be enabled with sleep" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.delayedShutdown.method=sleep" \
        --set "server.delayedShutdown.sleep.seconds=120" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" | yq -r -o=json -I=0 '.lifecycle' | tee -a /dev/stderr)
    [ "${actual}" == '{"preStop":{"exec":{"command":["/bin/sleep","120"]}}}' ]
}

@test "${kind}/delayedShutdown: can be enabled with mempool" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.workDir=-" \
        --set "server.delayedShutdown.method=mempool" \
        --set "server.terminationGracePeriodSeconds=120" \
        --set "server.delayedShutdown.mempool.pollSeconds=5" \
        --set "server.delayedShutdown.mempool.waitSeconds=30" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" | yq -r -o=json -I=0 '.lifecycle' | tee -a /dev/stderr)
    [[ "${actual}" == *"MEMPOOL.sess"* ]]
    [[ "${actual}" == *"sleep 5"* ]]
    [[ "${actual}" == *"sleep 30"* ]]

    # varnishstat must target the same instance as varnishd (-n)
    local actual=$(echo "$container" | yq -r '.lifecycle.preStop.exec.command[2]' | tee -a /dev/stderr)
    [[ "${actual}" == *'varnishstat -n "$VARNISH_WORKDIR" -1'* ]]
    local actual=$(echo "$container" | yq -r '.env[] | select(.name == "VARNISH_WORKDIR") | .name' | tee -a /dev/stderr)
    [ "${actual}" == "VARNISH_WORKDIR" ]
}

@test "${kind}/delayedShutdown/mempool: no -n when workDir empty" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.workDir=' \
        --set "server.delayedShutdown.method=mempool" \
        --set "server.terminationGracePeriodSeconds=120" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .lifecycle.preStop.exec.command[2]' |
            tee -a /dev/stderr)
    [[ "${actual}" == *'varnishstat -1'* ]]
}

@test "${kind}/delayedShutdown: can be enabled with shutdown_delay" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.delayedShutdown.method=shutdown_delay" \
        --set "server.delayedShutdown.shutdownDelay.seconds=120" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" | yq -r -o=json -I=0 '.lifecycle' | tee -a /dev/stderr)
    [ "${actual}" = "null" ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-p", "shutdown_close=off"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'shutdown_close=off' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-p", "shutdown_delay=120"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == 'shutdown_delay=120' ]
}

@test "${kind}/terminationGracePeriodSeconds: not enabled by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "null" ]
}

@test "${kind}/terminationGracePeriodSeconds: can be enabled" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.terminationGracePeriodSeconds=120" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "120" ]
}

@test "${kind}/terminationGracePeriodSeconds: can be enabled with delayedHaltSeconds" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.delayedHaltSeconds=60" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "120" ]
}

@test "${kind}/terminationGracePeriodSeconds: can be overriden by grace period seconds" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.terminationGracePeriodSeconds=180" \
        --set "server.delayedHaltSeconds=60" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "180" ]
}

@test "${kind}/terminationGracePeriodSeconds: do nothing with delayedShutdown sleep seconds" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.terminationGracePeriodSeconds=180" \
        --set "server.delayedShutdown.method=sleep" \
        --set "server.delayedShutdown.sleep.seconds=60" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "180" ]
}

@test "${kind}/terminationGracePeriodSeconds: do nothing with delayedShutdown mempool seconds" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.terminationGracePeriodSeconds=180" \
        --set "server.delayedShutdown.method=mempool" \
        --set "server.delayedShutdown.mempool.pollSeconds=1" \
        --set "server.delayedShutdown.mempool.waitSeconds=5" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "180" ]
}

@test "${kind}/terminationGracePeriodSeconds: do nothing with delayedShutdown shutdown_delay seconds" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.terminationGracePeriodSeconds=180" \
        --set "server.delayedShutdown.method=shutdown_delay" \
        --set "server.delayedShutdown.shutdownDelay.seconds=1" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "180" ]
}

@test "${kind}/terminationGracePeriodSeconds: derived from delayedShutdown sleep" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.delayedShutdown.method=sleep" \
        --set "server.delayedShutdown.sleep.seconds=120" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "180" ]
}

@test "${kind}/terminationGracePeriodSeconds: derived from default delayedShutdown sleep" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.delayedShutdown.method=sleep" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "150" ]
}

@test "${kind}/terminationGracePeriodSeconds: derived from delayedShutdown shutdown_delay" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.delayedShutdown.method=shutdown_delay" \
        --set "server.delayedShutdown.shutdownDelay.seconds=120" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "180" ]
}

@test "${kind}/terminationGracePeriodSeconds: adds delayedHaltSeconds and shutdown_delay" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.delayedHaltSeconds=30" \
        --set "server.delayedShutdown.method=shutdown_delay" \
        --set "server.delayedShutdown.shutdownDelay.seconds=90" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "180" ]
}

@test "${kind}/terminationGracePeriodSeconds: delayedHaltSeconds takes priority over sleep" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.delayedHaltSeconds=30" \
        --set "server.delayedShutdown.method=sleep" \
        --set "server.delayedShutdown.sleep.seconds=90" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "90" ]
}

@test "${kind}/terminationGracePeriodSeconds: delayedHaltSeconds with mempool does not fail" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.delayedHaltSeconds=30" \
        --set "server.delayedShutdown.method=mempool" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "90" ]
}

@test "${kind}/terminationGracePeriodSeconds: explicit value wins over delayedShutdown sleep" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.terminationGracePeriodSeconds=10" \
        --set "server.delayedShutdown.method=sleep" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "10" ]
}

@test "${kind}/terminationGracePeriodSeconds: nothing derived from a zero delay" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.delayedShutdown.method=sleep" \
        --set "server.delayedShutdown.sleep.seconds=0" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.terminationGracePeriodSeconds' |
            tee -a /dev/stderr)
    [ "${actual}" == "null" ]
}

@test "${kind}/terminationGracePeriodSeconds: mempool requires terminationGracePeriodSeconds" {
    cd "$(chart_dir)"

    run helm template \
        --set "server.kind=${kind}" \
        --set "server.delayedShutdown.method=mempool" \
        --namespace default \
        --show-only ${template} \
        .
    [ "$status" -ne 0 ]
    [[ "$output" == *"'server.terminationGracePeriodSeconds' must be set when 'server.delayedShutdown.method' is 'mempool'"* ]]
}

@test "${kind}/agent: not enabled by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? |
            select(.name == "'"${chart}"'-agent")' | tee -a /dev/stderr)
    [ "${actual}" == "" ]
}

@test "${kind}/agent: can be enabled" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_AGENT_NAME")' |
            tee -a /dev/stderr)
    [ "${actual}" == '' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-I", "/etc/varnish/shared/agent/cmds.cli"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/etc/varnish/shared/agent/cmds.cli' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" | tee -a /dev/stderr |
            yq -r 'length > 0' | tee -a /dev/stderr)
    [ "${actual}" = "true" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_AGENT_NAME") | .valueFrom' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"fieldRef":{"fieldPath":"metadata.name"}}' ]
}

@test "${kind}/agent: can be enabled without initAgent" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --set "server.initAgent.enabled=false" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_AGENT_NAME") | .valueFrom' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"fieldRef":{"fieldPath":"metadata.name"}}' ]

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-I", "/var/lib/varnish-controller/varnish-controller-agent/$(VARNISH_CONTROLLER_AGENT_NAME)/cmds.cli"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/var/lib/varnish-controller/varnish-controller-agent/$(VARNISH_CONTROLLER_AGENT_NAME)/cmds.cli' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" | tee -a /dev/stderr |
            yq -r 'length > 0' | tee -a /dev/stderr)
    [ "${actual}" = "true" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_AGENT_NAME") | .valueFrom' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"fieldRef":{"fieldPath":"metadata.name"}}' ]
}

@test "${kind}/agent: can be enabled without initAgent with useReleaseName" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.replicas=1" \
        --set "server.agent.enabled=true" \
        --set "server.initAgent.enabled=false" \
        --set "server.agent.useReleaseName=true" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    # A DaemonSet has one Pod per node: the Pod name is used
    if [ "${kind}" == "DaemonSet" ]; then
        local actual=$(echo "$container" |
            yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_AGENT_NAME") | .valueFrom' |
                tee -a /dev/stderr)
        [ "${actual}" == '{"fieldRef":{"fieldPath":"metadata.name"}}' ]
    else
        local actual=$(echo "$container" |
            yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_AGENT_NAME") | .value' |
                tee -a /dev/stderr)
        [ "${actual}" == 'release-name' ]
    fi

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index(["-I", "/var/lib/varnish-controller/varnish-controller-agent/$(VARNISH_CONTROLLER_AGENT_NAME)/cmds.cli"]) + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/var/lib/varnish-controller/varnish-controller-agent/$(VARNISH_CONTROLLER_AGENT_NAME)/cmds.cli' ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" | tee -a /dev/stderr |
            yq -r 'length > 0' | tee -a /dev/stderr)
    [ "${actual}" = "true" ]

    # A DaemonSet has one Pod per node: the Pod name is used
    if [ "${kind}" == "DaemonSet" ]; then
        local actual=$(echo "$container" |
            yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_AGENT_NAME") | .valueFrom' |
                tee -a /dev/stderr)
        [ "${actual}" == '{"fieldRef":{"fieldPath":"metadata.name"}}' ]
    else
        local actual=$(echo "$container" |
            yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_AGENT_NAME") | .value' |
                tee -a /dev/stderr)
        [ "${actual}" == 'release-name' ]
    fi
}

@test "${kind}/agent: can be enabled with custom http port" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'server.http.enabled=true' \
        --set 'server.http.port=8090' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_VARNISH_HOST") | .valueFrom' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"fieldRef":{"fieldPath":"status.podIP"}}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_VARNISH_PORT") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == "8090" ]
}

@test "${kind}/agent: still fails without HTTP" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'server.http.enabled=false' \
        --set 'server.tls.enabled=true' \
        --namespace default \
        --show-only ${template} \
        . || true) 2>&1 |
        tee -a /dev/stderr)
    [[ "${actual}" == *"HTTP support must be enabled to enable Varnish Controller Agent"* ]]
}

@test "${kind}/agent: can be enabled with custom admin port" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'server.admin.address=0.0.0.0' \
        --set 'server.admin.port=9999' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_VARNISH_ADMIN_HOST") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == "0.0.0.0" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_VARNISH_ADMIN_PORT") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == "9999" ]

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -o=json -I=0 '.command' |
            jq -r -c '.[index("-T") + 1]' |
            tee -a /dev/stderr)
    [ "${actual}" == "0.0.0.0:9999" ]
}

@test "${kind}/agent: uses the pod secret" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local container=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent")' |
        tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r '.env[] | select(.name == "VARNISH_CONTROLLER_VARNISH_SECRET") | .value' |
        tee -a /dev/stderr)
    [ "${actual}" == "/etc/varnish/shared/secret" ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.mountPath == "/etc/varnish/secret")' |
        tee -a /dev/stderr)
    [ "${actual}" == '' ]
}

@test "${kind}/agent: can be enabled with private token" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.privateToken=private-token" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_PRIVATE_TOKEN")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_PRIVATE_TOKEN","valueFrom":{"secretKeyRef":{"name":"release-name-'"${chart}"'-agent-credentials","key":"private-token"}}}' ]
}

@test "${kind}/agent: inherits securityContext from global and agent" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'global.securityContext.hello=world' \
        --set 'server.securityContext.ignore-this=yes' \
        --set 'server.agent.securityContext.runAsUser=1001' \
        --set 'server.agent.securityContext.foo=baz' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .securityContext' | tee -a /dev/stderr)

    # Note: values.yaml has 'global.securityContext.runAsNonRoot=true' as the default;
    # we're testing that the values are merged and not replaced.
    [ "${actual}" == '{"foo":"baz","hello":"world","runAsNonRoot":true,"runAsUser":1001}' ]
}

@test "${kind}/agent: inherits securityContext from global and agent with global as a templated string" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local securityContext="
release-name: {{ .Release.Name }}
release-namespace: {{ .Release.Namespace }}
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "global.securityContext=${securityContext}" \
        --set 'server.securityContext.ignore-this=yes' \
        --set 'server.agent.securityContext.runAsUser=1001' \
        --set 'server.agent.securityContext.foo=baz' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .securityContext' | tee -a /dev/stderr)

    [ "${actual}" == '{"foo":"baz","release-name":"release-name","release-namespace":"default","runAsUser":1001}' ]
}

@test "${kind}/agent: inherits securityContext from global and agent with agent as a templated string" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local securityContext="
release-name: {{ .Release.Name }}
release-namespace: {{ .Release.Namespace }}
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'global.securityContext.hello=world' \
        --set 'server.securityContext.ignore-this=yes' \
        --set "server.agent.securityContext=${securityContext}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .securityContext' | tee -a /dev/stderr)

    # Note: values.yaml has 'global.securityContext.runAsNonRoot=true' as the default;
    # we're testing that the values are merged and not replaced.
    [ "${actual}" == '{"hello":"world","release-name":"release-name","release-namespace":"default","runAsNonRoot":true,"runAsUser":'"${default_uid}"'}' ]
}

@test "${kind}/agent: inherits securityContext from global and agent with both as a templated string" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local securityContext="
release-name: {{ .Release.Name }}
release-namespace: to-be-override
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "global.securityContext=${securityContext}" \
        --set 'server.securityContext.ignore-this=yes' \
        --set 'server.agent.securityContext=release-namespace: {{ .Release.Namespace }}' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .securityContext' | tee -a /dev/stderr)

    # Note: values.yaml has 'global.securityContext.runAsNonRoot=true' as the default;
    # we're testing that the values are merged and not replaced.
    [ "${actual}" == '{"release-name":"release-name","release-namespace":"default"}' ]
}

@test "${kind}/agent: inherits nats configuration from global" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_SERVER") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == '$(VARNISH_CONTROLLER_NATS_USER):$(VARNISH_CONTROLLER_NATS_PASS)@$(VARNISH_CONTROLLER_NATS_HOST)' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_USER") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == 'varnish-controller' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_PASS") | .valueFrom' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"secretKeyRef":{"name":"varnish-controller-credentials","key":"nats-varnish-password"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_HOST") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == 'varnish-controller-nats.default.svc.cluster.local:4222' ]
}

@test "${kind}/agent: inherits nats configuration from global with overridden values" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'global.natsServer.internal.namespace=varnish-controller' \
        --set 'global.natsServer.internal.releaseName=test' \
        --set 'global.natsServer.internal.clusterDomain=remote.local' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_SERVER") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == '$(VARNISH_CONTROLLER_NATS_USER):$(VARNISH_CONTROLLER_NATS_PASS)@$(VARNISH_CONTROLLER_NATS_HOST)' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_USER") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == 'varnish-controller' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_PASS") | .valueFrom' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"secretKeyRef":{"name":"varnish-controller-credentials","key":"nats-varnish-password"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_HOST") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == 'test-nats.varnish-controller.svc.remote.local:4222' ]
}

@test "${kind}/agent: inherits nats configuration from global with external secret" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'global.natsServer.internal.namespace=varnish-controller' \
        --set 'global.natsServer.internal.releaseName=test' \
        --set 'global.natsServer.internal.clusterDomain=remote.local' \
        --set 'global.natsServer.internal.passwordFrom.name=external-secret' \
        --set 'global.natsServer.internal.passwordFrom.key=nats-password' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_SERVER") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == '$(VARNISH_CONTROLLER_NATS_USER):$(VARNISH_CONTROLLER_NATS_PASS)@$(VARNISH_CONTROLLER_NATS_HOST)' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_USER") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == 'varnish-controller' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_PASS") | .valueFrom' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"secretKeyRef":{"name":"external-secret","key":"nats-password"}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_HOST") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == 'test-nats.varnish-controller.svc.remote.local:4222' ]
}

@test "${kind}/agent: inherits nats configuration from global with external nats" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'global.natsServer.externalAddress=nats.local:4222' \
        --set 'global.natsServer.internal.enabled=false' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_HOST")' |
            tee -a /dev/stderr)
    [ "${actual}" == '' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_USER")' |
            tee -a /dev/stderr)
    [ "${actual}" == '' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_PASS")' |
            tee -a /dev/stderr)
    [ "${actual}" == '' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_NATS_SERVER") | .value' |
            tee -a /dev/stderr)
    [ "${actual}" == 'nats.local:4222' ]
}

@test "${kind}/agent: cannot disable both external and internal nats" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'global.natsServer.externalAddress=' \
        --set 'global.natsServer.internal.enabled=false' \
        --namespace default \
        --show-only ${template} \
        . || true) 2>&1 |
        tee -a /dev/stderr)
    [[ "${actual}" == *"Either 'global.natsServer.internal.enabled' or 'global.natsServer.externalAddress' must be set"* ]]
}

@test "${kind}/agent/logLevel: no VARNISH_CONTROLLER_LOG with default values" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    # Counting fails the test if the agent container is missing
    local actual=$(echo "$object" |
        yq -r '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            [.env[]? | select(.name == "VARNISH_CONTROLLER_LOG")] | length' |
            tee -a /dev/stderr)
    [ "${actual}" == '0' ]
}

@test "${kind}/agent/logLevel: debug still sets VARNISH_CONTROLLER_LOG" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.logLevel=debug' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_LOG")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_LOG","value":"debug"}' ]
}

@test "${kind}/agent/logLevel: can be configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.logLevel=info' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_LOG")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_LOG","value":"info"}' ]
}

@test "${kind}/agent/extraEnvs: can be configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.extraEnvs.FOO=bar' \
        --set 'server.agent.extraEnvs.BAZ=bax' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "FOO")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FOO","value":"bar"}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "BAZ")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"BAZ","value":"bax"}' ]
}

@test "${kind}/agent/extraEnvs: can be configured as a templated string" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local extraEnvs="
- name: RELEASE_NAME
  value: {{ .Release.Name }}
- name: RELEASE_NAMESPACE
  value: {{ .Release.Namespace }}"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.extraEnvs=${extraEnvs}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "RELEASE_NAME")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"RELEASE_NAME","value":"release-name"}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "RELEASE_NAMESPACE")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"RELEASE_NAMESPACE","value":"default"}' ]
}

@test "${kind}/agent/extraEnvs: can be configured as a list" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.extraEnvs[0].name=FOO' \
        --set 'server.agent.extraEnvs[0].value=bar' \
        --set 'server.agent.extraEnvs[1].name=BAZ' \
        --set 'server.agent.extraEnvs[1].value=bax' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "FOO")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FOO","value":"bar"}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "BAZ")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"BAZ","value":"bax"}' ]
}

@test "${kind}/agent/extraEnvs: can be configured as a list of non-value literalFrom" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.extraEnvs[0].name=FROM_CONFIGMAP' \
        --set 'server.agent.extraEnvs[0].valueFrom.configMapKeyRef.name=my-configmap' \
        --set 'server.agent.extraEnvs[0].valueFrom.configMapKeyRef.key=my-key' \
        --set 'server.agent.extraEnvs[1].name=FROM_SECRET' \
        --set 'server.agent.extraEnvs[1].valueFrom.secretKeyRef.name=my-secret' \
        --set 'server.agent.extraEnvs[1].valueFrom.secretKeyRef.key=my-key' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "FROM_CONFIGMAP")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FROM_CONFIGMAP","valueFrom":{"configMapKeyRef":{"key":"my-key","name":"my-configmap"}}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "FROM_SECRET")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FROM_SECRET","valueFrom":{"secretKeyRef":{"key":"my-key","name":"my-secret"}}}' ]
}

@test "${kind}/agent/tags: unset by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_TAGS")' |
            tee -a /dev/stderr)
    [ "${actual}" == '' ]
}

@test "${kind}/agent/tags: can be configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.tags[0]=tokyodc' \
        --set 'server.agent.tags[1]=highmem' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_TAGS")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_TAGS","value":"tokyodc,highmem"}' ]
}

@test "${kind}/agent/location: unset by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_LONGITUDE")' |
            tee -a /dev/stderr)
    [ "${actual}" == '' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_LATITUDE")' |
            tee -a /dev/stderr)
    [ "${actual}" == '' ]
}

@test "${kind}/agent/location: can be configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.location.latitude=37.354107' \
        --set 'server.agent.location.longitude=-121.955238' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_LATITUDE")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_LATITUDE","value":"37.354107"}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .env[]? | select(.name == "VARNISH_CONTROLLER_LONGITUDE")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_LONGITUDE","value":"-121.955238"}' ]
}

@test "${kind}/agent/resources: inherits resources from global and agent" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'global.resources.limits.cpu=100m' \
        --set 'global.resources.requests.cpu=100m' \
        --set 'server.resources.ignore-this=yes' \
        --set 'server.agent.resources.limits.cpu=500m' \
        --set 'server.agent.resources.limits.memory=512Mi' \
        --set 'server.agent.resources.requests.memory=128Mi' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == '{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"100m","memory":"128Mi"}}' ]
}

@test "${kind}/agent/resources: inherits resources from global and agent with global as a templated string" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local resources="
limits:
  cpu: 500m
  memory: 512Mi
requests:
  memory: 128Mi
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'global.resources.limits.cpu=100m' \
        --set 'global.resources.requests.cpu=100m' \
        --set 'server.resources.ignore-this=yes' \
        --set "server.agent.resources=${resources}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == '{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"100m","memory":"128Mi"}}' ]
}

@test "${kind}/agent/resources: inherits resources from global and agent with server as a templated string" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local resources="
limits:
  cpu: 100m
requests:
  cpu: 100m
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "global.resources=${resources}" \
        --set 'server.resources.ignore-this=yes' \
        --set 'server.agent.resources.limits.cpu=500m' \
        --set 'server.agent.resources.limits.memory=512Mi' \
        --set 'server.agent.resources.requests.memory=128Mi' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == '{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"100m","memory":"128Mi"}}' ]
}

@test "${kind}/agent/resources: inherits resources from global and agent with both as a templated string" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local globalResources="
limits:
  cpu: 100m
requests:
  cpu: 100m
"

    local resources="
limits:
  cpu: 500m
  memory: 512Mi
requests:
  memory: 128Mi
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "global.resources=${globalResources}" \
        --set 'server.resources.ignore-this=yes' \
        --set "server.agent.resources=${resources}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == '{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"100m","memory":"128Mi"}}' ]
}

@test "${kind}/agent/resources: not configured by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == 'null' ]
}

@test "${kind}/agent/persistence: not configured by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --namespace default \
        --show-only ${template} \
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
            .spec.template.spec.volumes[]? | select(.name == "release-name-varnish-controller")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-varnish-controller","emptyDir":{}}' ]
}

@test "${kind}/agent/vcl: use the bundled vcl by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" = '' ]
}

@test "${kind}/agent/vcl: included with controller agent" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local vclConfig='
vcl 4.1;

backend {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.vclConfig=${vclConfig}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-vcl","mountPath":"/etc/varnish/default.vcl","subPath":"default.vcl"}' ]
}

@test "${kind}/agent/vcl: included with controller agent when configured via vclConfigs" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local vclConfig='
vcl 4.1;

backend {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.vclConfig=" \
        --set 'server.vclConfigs.default\.vcl='"${vclConfig}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-vcl","mountPath":"/etc/varnish/default.vcl","subPath":"default.vcl"}' ]
}

@test "${kind}/agent/vcl: included with controller agent when configured via vclConfigs with extra vcls" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local vclConfig='
vcl 4.1;

backend {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local extraVclConfig='
vcl 4.1;

default {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8000";
}'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.vclConfig=${vclConfig}" \
        --set 'server.vclConfigs.main\.vcl='"${extraVclConfig}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-vcl","mountPath":"/etc/varnish/default.vcl","subPath":"default.vcl"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl-main-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-vcl-main-vcl","mountPath":"/etc/varnish/main.vcl","subPath":"main.vcl"}' ]
}

@test "${kind}/agent/vcl: included with controller agent when configured via vclConfigs with extra vcls with default.vcl" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local vclConfig='
vcl 4.1;

backend {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local extraVclConfig='
vcl 4.1;

default {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8000";
}'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.vclConfig=" \
        --set 'server.vclConfigs.default\.vcl='"${vclConfig}" \
        --set 'server.vclConfigs.main\.vcl='"${extraVclConfig}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-vcl","mountPath":"/etc/varnish/default.vcl","subPath":"default.vcl"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl-main-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-vcl-main-vcl","mountPath":"/etc/varnish/main.vcl","subPath":"main.vcl"}' ]
}

@test "${kind}/agent/vcl: included with controller agent when configured via vclConfigs with extra vcls with alternative names" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local vclConfig='
vcl 4.1;

backend {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local extraVclConfig='
vcl 4.1;

default {{ .Release.Name }} {
  .host = "127.0.0.1";
  .port = "8000";
}'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.vclConfig=" \
        --set 'server.vclConfigPath=/etc/varnish/varnish.vcl' \
        --set 'server.vclConfigs.varnish\.vcl='"${vclConfig}" \
        --set 'server.vclConfigs.main\.vcl='"${extraVclConfig}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-vcl","mountPath":"/etc/varnish/varnish.vcl","subPath":"varnish.vcl"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl-main-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-vcl-main-vcl","mountPath":"/etc/varnish/main.vcl","subPath":"main.vcl"}' ]
}

@test "${kind}/agent/vcl: included with controller agent when relocated" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local vclConfig='
vcl 4.1;

backend default {
  .host = "127.0.0.1";
  .port = "8080";
}'

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.vclConfig=${vclConfig}" \
        --set "server.vclConfigPath=/etc/varnish/varnish.vcl" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.volumeMounts[] | select(.name == "release-name-config-vcl")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"release-name-config-vcl","mountPath":"/etc/varnish/varnish.vcl","subPath":"varnish.vcl"}' ]
}

@test "${kind}/agent/extraArgs: not configured by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .command' |
            tee -a /dev/stderr)
    [ "${actual}" == '["/usr/bin/varnish-controller-agent"]' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .args' |
            tee -a /dev/stderr)
    [ "${actual}" == 'null' ]
}

@test "${kind}/agent/extraArgs: can be configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.extraArgs[0]=-help" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .command' |
            tee -a /dev/stderr)
    [ "${actual}" == '["/usr/bin/varnish-controller-agent"]' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .args' |
            tee -a /dev/stderr)
    [ "${actual}" == '["-help"]' ]
}

@test "${kind}/agent/extraVolumeMounts: can be configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.extraVolumeMounts[0].name=varnish-data' \
        --set 'server.agent.extraVolumeMounts[0].mountPath=/var/data' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .volumeMounts[]? | select(.name == "varnish-data")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"mountPath":"/var/data","name":"varnish-data"}' ]
}

@test "${kind}/agent/extraVolumeMounts: can be configured as templated string" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local extraVolumeMounts="
- name: {{ .Release.Name }}-data
  mountPath: /var/data"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.extraVolumeMounts=${extraVolumeMounts}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-agent") |
            .volumeMounts[]? | select(.name == "release-name-data")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"name":"release-name-data","mountPath":"/var/data"}' ]
}

@test "${kind}/agent/autoRemove/vcli: can be enabled with agent" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --set "server.agent.autoRemove.method=vcli" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? |
            select(.name == "'"${chart}"'-vcli")' | tee -a /dev/stderr |
            yq -r 'length > 0' | tee -a /dev/stderr)
    [ "${actual}" = "true" ]
}

@test "${kind}/agent/autoRemove/vcli: ignored if agent is not enabled" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.autoRemove.method=vcli" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? |
            select(.name == "'"${chart}"'-vcli")' | tee -a /dev/stderr)
    [ "${actual}" = "" ]
}

@test "${kind}/agent/autoRemove/vcli: can be configured with username and password" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --set "server.agent.autoRemove.method=vcli" \
        --set "server.agent.autoRemove.vcli.username=guest" \
        --set "server.agent.autoRemove.vcli.password=passw0rd" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_CLI_USERNAME")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_CLI_USERNAME","value":"guest"}' ]

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_CLI_PASSWORD")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_CLI_PASSWORD","valueFrom":{"secretKeyRef":{"name":"release-name-'"${chart}"'-agent-credentials","key":"vcli-password"}}}' ]
}

@test "${kind}/agent/autoRemove/vcli: can be configured with passwordFrom" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --set "server.agent.autoRemove.method=vcli" \
        --set "server.agent.autoRemove.vcli.passwordFrom.name=my-secret" \
        --set "server.agent.autoRemove.vcli.passwordFrom.key=password-key" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_CLI_PASSWORD")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_CLI_PASSWORD","valueFrom":{"secretKeyRef":{"name":"my-secret","key":"password-key"}}}' ]
}

@test "${kind}/agent/autoRemove/vcli: can be configured to skip certificate verification" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --set "server.agent.autoRemove.method=vcli" \
        --set "server.agent.autoRemove.vcli.insecure=true" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_CLI_INSECURE")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_CLI_INSECURE","value":"true"}' ]
}

@test "${kind}/agent/autoRemove/vcli: configured to use internal varnish-controller by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --set "server.agent.autoRemove.method=vcli" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_CLI_ENDPOINT")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_CLI_ENDPOINT","value":"http://varnish-controller-apigw.default.svc.cluster.local:8080"}' ]
}

@test "${kind}/agent/autoRemove/vcli: can be configured to use internal controller in a different namespace" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --set "server.agent.autoRemove.method=vcli" \
        --set "server.agent.autoRemove.vcli.internal.namespace=other-namespace" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_CLI_ENDPOINT")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_CLI_ENDPOINT","value":"http://varnish-controller-apigw.other-namespace.svc.cluster.local:8080"}' ]
}

@test "${kind}/agent/autoRemove/vcli: can be configured to use internal controller with a different release name" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --set "server.agent.autoRemove.method=vcli" \
        --set "server.agent.autoRemove.vcli.internal.releaseName=vc" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_CLI_ENDPOINT")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_CLI_ENDPOINT","value":"http://vc-apigw.default.svc.cluster.local:8080"}' ]
}

@test "${kind}/agent/autoRemove/vcli: can be configured to use internal controller with a different port" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --set "server.agent.autoRemove.method=vcli" \
        --set "server.agent.autoRemove.vcli.internal.port=8888" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_CLI_ENDPOINT")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_CLI_ENDPOINT","value":"http://varnish-controller-apigw.default.svc.cluster.local:8888"}' ]
}

@test "${kind}/agent/autoRemove/vcli: can be configured to use internal controller on port 80" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --set "server.agent.autoRemove.method=vcli" \
        --set "server.agent.autoRemove.vcli.internal.port=80" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_CLI_ENDPOINT")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_CLI_ENDPOINT","value":"http://varnish-controller-apigw.default.svc.cluster.local"}' ]
}

@test "${kind}/agent/autoRemove/vcli: can be configured to use internal controller with https on port 443" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --set "server.agent.autoRemove.method=vcli" \
        --set "server.agent.autoRemove.vcli.internal.https=true" \
        --set "server.agent.autoRemove.vcli.internal.port=443" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_CLI_ENDPOINT")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_CLI_ENDPOINT","value":"https://varnish-controller-apigw.default.svc.cluster.local"}' ]
}

@test "${kind}/agent/autoRemove/vcli: can be configured to use internal controller with https on non-port 443" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --set "server.agent.autoRemove.method=vcli" \
        --set "server.agent.autoRemove.vcli.internal.https=true" \
        --set "server.agent.autoRemove.vcli.internal.port=4444" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_CLI_ENDPOINT")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_CLI_ENDPOINT","value":"https://varnish-controller-apigw.default.svc.cluster.local:4444"}' ]
}

@test "${kind}/agent/autoRemove/vcli: can be configured with external controller" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --set "server.agent.autoRemove.method=vcli" \
        --set "server.agent.autoRemove.vcli.externalAddress=https://varnish-controller.example.com" \
        --set "server.agent.autoRemove.vcli.internal.enabled=false" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli")' |
            tee -a /dev/stderr)

    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.env[]? | select(.name == "VARNISH_CONTROLLER_CLI_ENDPOINT")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"VARNISH_CONTROLLER_CLI_ENDPOINT","value":"https://varnish-controller.example.com"}' ]
}

@test "${kind}/agent/autoRemove/vcli: configured with autoRemoveAgent by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.agent.enabled=true" \
        --set "server.agent.autoRemove.method=vcli" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli")' |
            tee -a /dev/stderr)

    # Note: the script is actually tested in E2E
    local actual=$(echo "$container" |
        yq -r -o=json -I=0 '.lifecycle.preStop.exec.command[0]' |
            tee -a /dev/stderr)
    [ "${actual}" == '/bin/sh' ]
}

@test "${kind}/agent/autoRemove/vcli/extraEnvs: can be configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --set 'server.agent.autoRemove.vcli.extraEnvs.FOO=bar' \
        --set 'server.agent.autoRemove.vcli.extraEnvs.BAZ=bax' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .env[]? | select(.name == "FOO")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FOO","value":"bar"}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .env[]? | select(.name == "BAZ")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"BAZ","value":"bax"}' ]
}

@test "${kind}/agent/autoRemove/vcli/extraEnvs: can be configured as a templated string" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local extraEnvs="
- name: RELEASE_NAME
  value: {{ .Release.Name }}
- name: RELEASE_NAMESPACE
  value: {{ .Release.Namespace }}"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --set "server.agent.autoRemove.vcli.extraEnvs=${extraEnvs}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .env[]? | select(.name == "RELEASE_NAME")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"RELEASE_NAME","value":"release-name"}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .env[]? | select(.name == "RELEASE_NAMESPACE")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"RELEASE_NAMESPACE","value":"default"}' ]
}

@test "${kind}/agent/autoRemove/vcli/extraEnvs: can be configured as a list" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --set 'server.agent.autoRemove.vcli.extraEnvs[0].name=FOO' \
        --set 'server.agent.autoRemove.vcli.extraEnvs[0].value=bar' \
        --set 'server.agent.autoRemove.vcli.extraEnvs[1].name=BAZ' \
        --set 'server.agent.autoRemove.vcli.extraEnvs[1].value=bax' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .env[]? | select(.name == "FOO")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FOO","value":"bar"}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .env[]? | select(.name == "BAZ")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"BAZ","value":"bax"}' ]
}

@test "${kind}/agent/autoRemove/extraEnvs: can be configured as a list of non-value literalFrom" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --set 'server.agent.autoRemove.vcli.extraEnvs[0].name=FROM_CONFIGMAP' \
        --set 'server.agent.autoRemove.vcli.extraEnvs[0].valueFrom.configMapKeyRef.name=my-configmap' \
        --set 'server.agent.autoRemove.vcli.extraEnvs[0].valueFrom.configMapKeyRef.key=my-key' \
        --set 'server.agent.autoRemove.vcli.extraEnvs[1].name=FROM_SECRET' \
        --set 'server.agent.autoRemove.vcli.extraEnvs[1].valueFrom.secretKeyRef.name=my-secret' \
        --set 'server.agent.autoRemove.vcli.extraEnvs[1].valueFrom.secretKeyRef.key=my-key' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .env[]? | select(.name == "FROM_CONFIGMAP")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FROM_CONFIGMAP","valueFrom":{"configMapKeyRef":{"key":"my-key","name":"my-configmap"}}}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .env[]? | select(.name == "FROM_SECRET")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FROM_SECRET","valueFrom":{"secretKeyRef":{"key":"my-key","name":"my-secret"}}}' ]
}

@test "${kind}/agent/autoRemove/vcli/resources: can be configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --set 'server.agent.autoRemove.vcli.resources.limits.cpu=500m' \
        --set 'server.agent.autoRemove.vcli.resources.limits.memory=512Mi' \
        --set 'server.agent.autoRemove.vcli.resources.requests.cpu=100m' \
        --set 'server.agent.autoRemove.vcli.resources.requests.memory=128Mi' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == '{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"100m","memory":"128Mi"}}' ]
}

@test "${kind}/agent/autoRemove/vcli/resources: not configured by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == 'null' ]
}

@test "${kind}/agent/autoRemove/vcli/extraVolumeMounts: can be configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --set 'server.agent.autoRemove.vcli.extraVolumeMounts[0].name=varnish-data' \
        --set 'server.agent.autoRemove.vcli.extraVolumeMounts[0].mountPath=/var/data' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .volumeMounts[]? | select(.name == "varnish-data")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"mountPath":"/var/data","name":"varnish-data"}' ]
}

@test "${kind}/agent/autoRemove/vcli/extraVolumeMounts: can be configured as templated string" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local extraVolumeMounts="
- name: {{ .Release.Name }}-data
  mountPath: /var/data"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --set "server.agent.autoRemove.vcli.extraVolumeMounts=${extraVolumeMounts}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .volumeMounts[]? | select(.name == "release-name-data")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"name":"release-name-data","mountPath":"/var/data"}' ]
}

@test "${kind}/agent/autoRemove/vcli: start command does not call vcli login" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local start=$(echo "$object" |
        yq -r '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .command[2]' |
            tee -a /dev/stderr)

    [[ "${start}" != *"vcli"* ]]
    [[ "${start}" == *"sleep inf"* ]]
    # PID 1 ignores SIGTERM unless it installs a handler.
    [[ "${start}" == *"trap 'exit 0' TERM"* ]]
    echo "${start}" | sh -n
}

@test "${kind}/agent/autoRemove/vcli: start command stops on SIGTERM" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local start=$(echo "$object" |
        yq -r '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .command[2]')

    # "sleep inf" is replaced so that a failing test leaves nothing behind.
    start=$(echo "${start}" | sed 's/sleep inf/sleep 5/')

    sh -c "${start}" 3>&- &
    local pid=$!
    sleep 0.5
    kill -TERM "${pid}"

    local status=0
    wait "${pid}" || status=$?
    [ "${status}" -eq 0 ]
}

@test "${kind}/agent/autoRemove/vcli: preStop loop has a deadline" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local prestop=$(echo "$object" |
        yq -r '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .lifecycle.preStop.exec.command[2]' |
            tee -a /dev/stderr)

    # Kubernetes' default grace period of 30 seconds, minus 5.
    [[ "${prestop}" == *"deadline=25"$'\n'* ]]
    [[ "${prestop}" == *'-ge "${deadline}"'* ]]
    echo "${prestop}" | sh -n
}

@test "${kind}/agent/autoRemove/vcli: preStop deadline follows terminationGracePeriodSeconds" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --set 'server.terminationGracePeriodSeconds=90' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local prestop=$(echo "$object" |
        yq -r '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .lifecycle.preStop.exec.command[2]' |
            tee -a /dev/stderr)
    [[ "${prestop}" == *"deadline=85"$'\n'* ]]

    local actual=$(echo "$object" |
        yq -r '.spec.template.spec.terminationGracePeriodSeconds' |
        tee -a /dev/stderr)
    [ "${actual}" == "90" ]
}

@test "${kind}/agent/autoRemove/vcli: preStop deadline follows the derived grace period" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --set 'server.delayedShutdown.method=sleep' \
        --set 'server.delayedShutdown.sleep.seconds=120' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r '.spec.template.spec.terminationGracePeriodSeconds' |
        tee -a /dev/stderr)
    [ "${actual}" == "180" ]

    local prestop=$(echo "$object" |
        yq -r '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .lifecycle.preStop.exec.command[2]' |
            tee -a /dev/stderr)
    [[ "${prestop}" == *"deadline=175"$'\n'* ]]
}

@test "${kind}/agent/autoRemove/vcli: preStop deadline is at least one second" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --set 'server.terminationGracePeriodSeconds=3' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local prestop=$(echo "$object" |
        yq -r '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .lifecycle.preStop.exec.command[2]' |
            tee -a /dev/stderr)
    [[ "${prestop}" == *"deadline=1"$'\n'* ]]
}

@test "${kind}/agent/autoRemove/vcli: preStop retries login" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local prestop=$(echo "$object" |
        yq -r '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .lifecycle.preStop.exec.command[2]' |
            tee -a /dev/stderr)

    # The only login is the condition of an "if" inside the loop.
    [ "$(echo "${prestop}" | grep -c 'vcli login')" -eq 1 ]
    [ "$(echo "${prestop}" | grep 'vcli login' | sed 's/^ *//')" == "if vcli login; then" ]

    # Login fails twice, then the agent is listed and removed.
    local calls="${BATS_TEST_TMPDIR}/vcli-calls"
    local stub='
        vcli() {
            echo "$*" >>"'"${calls}"'"
            case "$1" in
            login) [ "$(grep -c "^login" "'"${calls}"'")" -ge 3 ] ;;
            agent) [ "$2" != list ] || echo "42,pod-0" ;;
            esac
        }
        VARNISH_CONTROLLER_AGENT_NAME=pod-0
    '
    run timeout 30 sh -c "${stub}${prestop}"
    [ "$status" -eq 0 ]
    [ "$(grep -c '^login' "${calls}")" -eq 3 ]
    [ "$(tail -n1 "${calls}")" == "agent delete -y 42" ]
}

@test "${kind}/agent/autoRemove/vcli: preStop output is not sent to PID 1 with a shared process namespace" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local share
    for share in false true; do
        local object=$((helm template \
            --set "server.kind=${kind}" \
            --set 'server.agent.enabled=true' \
            --set "server.agent.autoRemove.method=vcli" \
            --set "server.shareProcessNamespace=${share}" \
            --namespace default \
            --show-only ${template} \
            . || render_failed) |
            tee -a /dev/stderr)

        local actual=$(echo "$object" |
            yq -r '
                .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
                .lifecycle.preStop.exec.command[2]' |
            grep -c '/proc/1/fd' || true)
        if [ "${share}" == "true" ]; then
            [ "${actual}" == "0" ]
        else
            [ "${actual}" != "0" ]
        fi
    done
}

@test "${kind}/agent/autoRemove/vcli: preStop gives up with exit 0" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.agent.autoRemove.method=vcli" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local prestop=$(echo "$object" |
        yq -r '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-vcli") |
            .lifecycle.preStop.exec.command[2]')

    # The Controller API never answers: the hook must end, and with success,
    # so that the Pod terminates.
    local calls="${BATS_TEST_TMPDIR}/vcli-calls"
    local stub='
        vcli() { echo "$*" >>"'"${calls}"'"; return 1; }
        VARNISH_CONTROLLER_AGENT_NAME=pod-0
    '
    prestop=$(echo "${prestop}" | sed 's/deadline=[0-9]*/deadline=1/')
    run timeout 30 sh -c "${stub}${prestop}"
    [ "$status" -eq 0 ]
    ! grep -qv '^login' "${calls}"
}

@test "${kind}/initAgent: enabled by default" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "init-agent") |
            length > 0' |
            tee -a /dev/stderr)

    [ "${actual}" == 'true' ]
}

@test "${kind}/initAgent/extraVolumeMounts: can be configured" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'server.initAgent.extraVolumeMounts[0].name=varnish-data' \
        --set 'server.initAgent.extraVolumeMounts[0].mountPath=/var/data' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "init-agent") |
            .volumeMounts[]? | select(.name == "varnish-data")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"mountPath":"/var/data","name":"varnish-data"}' ]
}

@test "${kind}/initAgent/extraVolumeMounts: can be configured as templated string" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local extraVolumeMounts="
- name: {{ .Release.Name }}-data
  mountPath: /var/data"
    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set "server.initAgent.extraVolumeMounts=${extraVolumeMounts}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.initContainers[]? | select(.name == "init-agent") |
            .volumeMounts[]? | select(.name == "release-name-data")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"name":"release-name-data","mountPath":"/var/data"}' ]
}

@test "${kind}/varnishncsa: can be disabled" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.varnishncsa.enabled=false" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa")' |
            tee -a /dev/stderr)

    [ "${actual}" == "" ]
}

@test "${kind}/varnishncsa: inherits securityContext from global and varnishncsa" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'global.securityContext.hello=world' \
        --set 'server.securityContext.ignore-this=yes' \
        --set 'server.varnishncsa.securityContext.runAsUser=1001' \
        --set 'server.varnishncsa.securityContext.foo=baz' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .securityContext' | tee -a /dev/stderr)

    # Note: values.yaml has 'global.securityContext.runAsNonRoot=true' as the default;
    # we're testing that the values are merged and not replaced.
    [ "${actual}" == '{"foo":"baz","hello":"world","runAsNonRoot":true,"runAsUser":1001}' ]
}

@test "${kind}/varnishncsa: inherits securityContext from global and varnishncsa with global as a templated string" {
    cd "$(chart_dir)"

    local securityContext="
release-name: {{ .Release.Name }}
release-namespace: {{ .Release.Namespace }}
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.varnishncsa.enabled=true' \
        --set "global.securityContext=${securityContext}" \
        --set 'server.securityContext.ignore-this=yes' \
        --set 'server.varnishncsa.securityContext.runAsUser=1001' \
        --set 'server.varnishncsa.securityContext.foo=baz' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .securityContext' | tee -a /dev/stderr)

    [ "${actual}" == '{"foo":"baz","release-name":"release-name","release-namespace":"default","runAsUser":1001}' ]
}

@test "${kind}/varnishncsa: inherits securityContext from global and varnishncsa with varnishncsa as a templated string" {
    cd "$(chart_dir)"

    local securityContext="
release-name: {{ .Release.Name }}
release-namespace: {{ .Release.Namespace }}
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.varnishncsa.enabled=true' \
        --set 'global.securityContext.hello=world' \
        --set 'server.securityContext.ignore-this=yes' \
        --set "server.varnishncsa.securityContext=${securityContext}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .securityContext' | tee -a /dev/stderr)

    # Note: values.yaml has 'global.securityContext.runAsNonRoot=true' as the default;
    # we're testing that the values are merged and not replaced.
    [ "${actual}" == '{"hello":"world","release-name":"release-name","release-namespace":"default","runAsNonRoot":true,"runAsUser":'"${default_uid}"'}' ]
}

@test "${kind}/varnishncsa: inherits securityContext from global and varnishncsa with both as a templated string" {
    cd "$(chart_dir)"

    local securityContext="
release-name: {{ .Release.Name }}
release-namespace: to-be-override
"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.varnishncsa.enabled=true' \
        --set "global.securityContext=${securityContext}" \
        --set 'server.securityContext.ignore-this=yes' \
        --set 'server.varnishncsa.securityContext=release-namespace: {{ .Release.Namespace }}' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .securityContext' | tee -a /dev/stderr)

    # Note: values.yaml has 'global.securityContext.runAsNonRoot=true' as the default;
    # we're testing that the values are merged and not replaced.
    [ "${actual}" == '{"release-name":"release-name","release-namespace":"default"}' ]
}

@test "${kind}/varnishncsa/extraArgs: can be configured" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.varnishncsa.extraArgs[0]=--help' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .args' |
            jq -r -c 'index(["--help"])' |
            tee -a /dev/stderr)

    [ "${actual}" != "null" ]
}

@test "${kind}/varnishncsa/extraArgs: list items are passed as single string arguments" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.workDir=' \
        --set-json 'server.varnishncsa.extraArgs=["-F", "%h %r", "-t", 3]' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") | .args' |
            tee -a /dev/stderr)
    [ "${actual}" == '["-F","%h %r","-t","3"]' ]
}

@test "${kind}/varnishncsa/extraArgs: can be configured as string" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.varnishncsa.extraArgs=--help' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .args' |
            jq -r -c 'index(["--help"])' |
            tee -a /dev/stderr)

    [ "${actual}" != 'null' ]
}

@test "${kind}/varnishncsa: targets varnishd workdir without extraArgs" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.workDir=-' \
        --set-json 'server.varnishncsa.extraArgs=[]' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .args' |
            tee -a /dev/stderr)
    [ "${actual}" == '["-n","$(VARNISH_WORKDIR)"]' ]
}

@test "${kind}/varnishncsa: no -n when workDir empty" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.workDir=' \
        --set-json 'server.varnishncsa.extraArgs=[]' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local container=$(echo "$object" |
        yq -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa")' |
            tee -a /dev/stderr)
    [ -n "${container}" ]

    local actual=$(echo "$container" | yq -o=json -I=0 '.args' | tee -a /dev/stderr)
    [ "${actual}" == 'null' ]
}

@test "${kind}/varnishncsa/image: inherit from ${chart} by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.image.repository=localhost/${chart}" \
        --set "server.image.tag=latest" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .image' |
            tee -a /dev/stderr)

    [ "${actual}" == "localhost/${chart}:latest" ]
}

@test "${kind}/varnishncsa/image: can be overridden" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.image.repository=localhost/${chart}" \
        --set "server.image.tag=latest" \
        --set "server.varnishncsa.image.repository=localhost/${chart}-ncsa" \
        --set "server.varnishncsa.image.tag=ncsa-latest" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .image' |
            tee -a /dev/stderr)

    [ "${actual}" == "localhost/${chart}-ncsa:ncsa-latest" ]
}

@test "${kind}/varnishncsa/resources: can be configured" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.varnishncsa.resources.limits.cpu=500m' \
        --set 'server.varnishncsa.resources.limits.memory=512Mi' \
        --set 'server.varnishncsa.resources.requests.cpu=100m' \
        --set 'server.varnishncsa.resources.requests.memory=128Mi' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == '{"limits":{"cpu":"500m","memory":"512Mi"},"requests":{"cpu":"100m","memory":"128Mi"}}' ]
}

@test "${kind}/varnishncsa/resources: not configured by default" {
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .resources' | tee -a /dev/stderr)

    [ "${actual}" == 'null' ]
}

@test "${kind}/varnishncsa/extraVolumeMounts: can be configured" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.varnishncsa.extraVolumeMounts[0].name=varnish-data' \
        --set 'server.varnishncsa.extraVolumeMounts[0].mountPath=/var/data' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .volumeMounts[]? | select(.name == "varnish-data")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"mountPath":"/var/data","name":"varnish-data"}' ]
}

@test "${kind}/varnishncsa/extraVolumeMounts: can be configured as templated string" {
    cd "$(chart_dir)"

    local extraVolumeMounts="
- name: {{ .Release.Name }}-data
  mountPath: /var/data"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.varnishncsa.extraVolumeMounts=${extraVolumeMounts}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .volumeMounts[]? | select(.name == "release-name-data")' |
            tee -a /dev/stderr)

    [ "${actual}" == '{"name":"release-name-data","mountPath":"/var/data"}' ]
}

@test "${kind}/extraManifests: do nothing with templated string without checksum flag" {
    cd "$(chart_dir)"

    cat <<EOF > "$BATS_RUN_TMPDIR"/values-"$BATS_TEST_NUMBER".yaml
extraManifests:
  - name: clusterrole
    data: |
      apiVersion: rbac.authorization.k8s.io/v1
      kind: ClusterRole
      metadata:
        name: {{ .Release.Name }}-clusterrole
      rules:
        - apiGroups: [""]
          resources: ["endpoints"]
          verbs: ["get", "list", "watch"]
  - name: clusterrolebinding
    data: |
      apiVersion: rbac.authorization.k8s.io/v1
      kind: ClusterRoleBinding
      metadata:
        name: {{ .Release.Name }}-clusterrolebinding
      roleRef:
        kind: ClusterRole
        name: {{ .Release.Name }}-clusterrole
        apiGroup: rbac.authorization.k8s.io
      subjects:
        - kind: ServiceAccount
          name: {{ .Release.Name }}
          namespace: {{ .Release.Namespace }}
EOF

    local object=$((helm template \
        -f "$BATS_RUN_TMPDIR"/values-"$BATS_TEST_NUMBER".yaml \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-extra-clusterrole"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'null' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-extra-clusterrolebinding"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'null' ]
}

@test "${kind}/extraManifests: can be configured with checksum with templated string" {
    cd "$(chart_dir)"

    cat <<EOF > "$BATS_RUN_TMPDIR"/values-"$BATS_TEST_NUMBER".yaml
extraManifests:
  - name: clusterrole
    checksum: true
    data: |
      apiVersion: rbac.authorization.k8s.io/v1
      kind: ClusterRole
      metadata:
        name: {{ .Release.Name }}-clusterrole
      rules:
        - apiGroups: [""]
          resources: ["endpoints"]
          verbs: ["get", "list", "watch"]
  - name: clusterrolebinding
    checksum: true
    data: |
      apiVersion: rbac.authorization.k8s.io/v1
      kind: ClusterRoleBinding
      metadata:
        name: {{ .Release.Name }}-clusterrolebinding
      roleRef:
        kind: ClusterRole
        name: {{ .Release.Name }}-clusterrole
        apiGroup: rbac.authorization.k8s.io
      subjects:
        - kind: ServiceAccount
          name: {{ .Release.Name }}
          namespace: {{ .Release.Namespace }}
EOF

    local object=$((helm template \
        -f "$BATS_RUN_TMPDIR"/values-"$BATS_TEST_NUMBER".yaml \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-extra-clusterrole"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'b341e3a03d6bb568e16c2ccbfdc281924ad1a771b73fd2c4198a54a6ce568ebe' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-extra-clusterrolebinding"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'ba049cef23c6407b1c3866a543d8b6cb6b52e01cc40b18774021761b3560424e' ]
}

@test "${kind}/extraManifests: do nothing with yaml object without checksum flag" {
    cd "$(chart_dir)"

    cat <<EOF > "$BATS_RUN_TMPDIR"/values-"$BATS_TEST_NUMBER".yaml
extraManifests:
  - name: clusterrole
    data:
      apiVersion: rbac.authorization.k8s.io/v1
      kind: ClusterRole
      metadata:
        name: varnish-enterprise-clusterrole
      rules:
        - apiGroups: [""]
          resources: ["endpoints"]
          verbs: ["get", "list", "watch"]
  - name: clusterrolebinding
    data:
      apiVersion: rbac.authorization.k8s.io/v1
      kind: ClusterRoleBinding
      metadata:
        name: varnish-enterprise-clusterrolebinding
      roleRef:
        kind: ClusterRole
        name: varnish-enterprise-clusterrole
        apiGroup: rbac.authorization.k8s.io
      subjects:
        - kind: ServiceAccount
          name: varnish-enterprise
          namespace: default
EOF

    local object=$((helm template \
        -f "$BATS_RUN_TMPDIR"/values-"$BATS_TEST_NUMBER".yaml \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-extra-clusterrole"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'null' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-extra-clusterrolebinding"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'null' ]
}

@test "${kind}/extraManifests: can be configured with checksum with yaml object" {
    cd "$(chart_dir)"

    cat <<EOF > "$BATS_RUN_TMPDIR"/values-"$BATS_TEST_NUMBER".yaml
extraManifests:
  - name: clusterrole
    checksum: true
    data:
      apiVersion: rbac.authorization.k8s.io/v1
      kind: ClusterRole
      metadata:
        name: varnish-enterprise-clusterrole
      rules:
        - apiGroups: [""]
          resources: ["endpoints"]
          verbs: ["get", "list", "watch"]
  - name: clusterrolebinding
    checksum: true
    data:
      apiVersion: rbac.authorization.k8s.io/v1
      kind: ClusterRoleBinding
      metadata:
        name: varnish-enterprise-clusterrolebinding
      roleRef:
        kind: ClusterRole
        name: varnish-enterprise-clusterrole
        apiGroup: rbac.authorization.k8s.io
      subjects:
        - kind: ServiceAccount
          name: varnish-enterprise
          namespace: default
EOF

    local object=$((helm template \
        -f "$BATS_RUN_TMPDIR"/values-"$BATS_TEST_NUMBER".yaml \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-extra-clusterrole"' |
            tee -a /dev/stderr)
    [ "${actual}" = 'dd5731f8b37e11291ee9d37e4efdae991f3b58c4f863d75b3faac538a4df6ab3' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.metadata.annotations."checksum/release-name-extra-clusterrolebinding"' |
            tee -a /dev/stderr)
    [ "${actual}" = '52e43eed97374991f0ca4fd84283acbbf54134898bb5b36c4dc70a03ce595805' ]
}

@test "${kind}/licenseSecret: creates a license volume and volumeMounts" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local object=$((helm template \
        --set 'server.licenseSecret=test-value' \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '.spec.template.spec.volumes[]? | select(.name == "varnish-license-volume")' |
        tee -a /dev/stderr)

    [ "${actual}" == '{"name":"varnish-license-volume","secret":{"secretName":"test-value"}}' ]

    local actual=$(echo "$object" |
        yq -r '
        .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
        .volumeMounts[]? | select(.name == "varnish-license-volume") |
        .mountPath' |
        tee -a /dev/stderr)

    # Check if the extracted mountPath is the one we expect
    [ "${actual}" == "/etc/varnish/varnish-enterprise.lic" ]
}

@test "${kind}/licenseSecret: license volume and volumeMounts does not exist by default" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r '
            .spec.template.spec.volumes[]? | select(.name == "varnish-license-volume")' |
        tee -a /dev/stderr)

    [ -z "${actual}" ]

    local actual=$(echo "$object" |
        yq -r '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'") |
            .volumeMounts[]? | select(.name == "varnish-license-volume")' |
        tee -a /dev/stderr)

    [ -z "${actual}" ]
}

@test "${kind}/licenseSecret: no checksum annotation without a cluster" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    local actual=$((helm template \
        --set 'server.licenseSecret=test-value' \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) | tee -a /dev/stderr |
        yq -r '.spec.template.metadata.annotations // {} | keys | map(select(test("-license$"))) | length' |
        tee -a /dev/stderr)
    [ "${actual}" == "0" ]
}

@test "${kind}/licenseSecret: render succeeds when the Secret does not exist" {
    skip_unless_enterprise
    cd "$(chart_dir)"

    run -0 --separate-stderr helm template \
        --set 'server.licenseSecret=does-not-exist' \
        --set "server.kind=${kind}" \
        --namespace default \
        --show-only ${template} \
        .
    local actual=$(echo "$output" | yq -r '.kind' | tee -a /dev/stderr)
    [ "${actual}" == "${kind}" ]
}

@test "${kind}/extraEnvs: can be configured for varnishncsa" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.varnishncsa.extraEnvs.FOO=bar' \
        --set 'server.varnishncsa.extraEnvs.BAZ=bax' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .env[]? | select(.name == "FOO")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FOO","value":"bar"}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .env[]? | select(.name == "BAZ")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"BAZ","value":"bax"}' ]
}

@test "${kind}/extraEnvs: can be configured for varnishncsa as a templated string" {
    cd "$(chart_dir)"

    local extraEnvs="
- name: RELEASE_NAME
  value: {{ .Release.Name }}
- name: RELEASE_NAMESPACE
  value: {{ .Release.Namespace }}"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set "server.varnishncsa.extraEnvs=${extraEnvs}" \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .env[]? | select(.name == "RELEASE_NAME")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"RELEASE_NAME","value":"release-name"}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .env[]? | select(.name == "RELEASE_NAMESPACE")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"RELEASE_NAMESPACE","value":"default"}' ]
}

@test "${kind}/extraEnvs: can be configured for varnishncsa as a list" {
    cd "$(chart_dir)"

    local object=$((helm template \
        --set "server.kind=${kind}" \
        --set 'server.varnishncsa.extraEnvs[0].name=FOO' \
        --set 'server.varnishncsa.extraEnvs[0].value=bar' \
        --set 'server.varnishncsa.extraEnvs[1].name=FROM_SECRET' \
        --set 'server.varnishncsa.extraEnvs[1].valueFrom.secretKeyRef.name=my-secret' \
        --set 'server.varnishncsa.extraEnvs[1].valueFrom.secretKeyRef.key=my-key' \
        --namespace default \
        --show-only ${template} \
        . || render_failed) |
        tee -a /dev/stderr)

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .env[]? | select(.name == "FOO")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FOO","value":"bar"}' ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 '
            .spec.template.spec.containers[]? | select(.name == "'"${chart}"'-ncsa") |
            .env[]? | select(.name == "FROM_SECRET")' |
            tee -a /dev/stderr)
    [ "${actual}" == '{"name":"FROM_SECRET","valueFrom":{"secretKeyRef":{"key":"my-key","name":"my-secret"}}}' ]
}
