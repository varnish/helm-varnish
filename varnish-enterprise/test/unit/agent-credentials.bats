#!/usr/bin/env bats

load _helpers

CREDENTIALS_SECRET='release-name-varnish-enterprise-agent-credentials'
CHECKSUM='checksum/release-name-agent'

# Renders the whole chart with the agent enabled. Extra arguments are passed to
# "helm template".
render() {
    (helm template \
        --set 'server.agent.enabled=true' \
        "$@" \
        --namespace default \
        . || render_failed) | tee -a /dev/stderr
}

# Counts the lines of the objects other than Secrets that hold the given value,
# as is or base64-encoded.
leaks() {
    local value=$1
    yq 'select(.kind != "Secret")' |
        grep -c -F -e "${value}" -e "$(printf %s "${value}" | base64)" || true
}

# Prints the env entry of the given name, as JSON, once per container having it.
env_entry() {
    local name=$1
    yq -r -o=json -I=0 '
        select(.spec.template != null) |
        .spec.template.spec | ((.initContainers // []) + .containers)[] |
        .env[]? | select(.name == "'"${name}"'")' | tee -a /dev/stderr
}

credentials_secret() {
    yq -r -o=json -I=0 'select(.kind == "Secret" and .metadata.name == "'"${CREDENTIALS_SECRET}"'") | '"$1" |
        tee -a /dev/stderr
}

secret_names() {
    yq -r 'select(.kind == "Secret") | .metadata.name' | tee -a /dev/stderr
}

@test "credentials: privateToken is not in the workload" {
    cd "$(chart_dir)"

    for kind in Deployment StatefulSet DaemonSet; do
        local object=$(render \
            --set "server.kind=${kind}" \
            --set 'server.agent.privateToken=S3CR3T-TOKEN')

        local actual=$(echo "$object" | leaks S3CR3T-TOKEN)
        [ "${actual}" == "0" ]

        local actual=$(echo "$object" | env_entry VARNISH_CONTROLLER_PRIVATE_TOKEN)
        [ "${actual}" == '{"name":"VARNISH_CONTROLLER_PRIVATE_TOKEN","valueFrom":{"secretKeyRef":{"name":"'"${CREDENTIALS_SECRET}"'","key":"private-token"}}}' ]

        local actual=$(echo "$object" | credentials_secret '.data."private-token" | @base64d')
        [ "${actual}" == "S3CR3T-TOKEN" ]

        local actual=$(echo "$object" | credentials_secret '.data | keys')
        [ "${actual}" == '["private-token"]' ]

        local actual=$(echo "$object" | credentials_secret '.type')
        [ "${actual}" == 'Opaque' ]
    done
}

@test "credentials: privateTokenFrom renders secretKeyRef and no chart Secret" {
    cd "$(chart_dir)"

    for kind in Deployment StatefulSet DaemonSet; do
        local object=$(render \
            --set "server.kind=${kind}" \
            --set 'server.agent.privateTokenFrom.name=my-secret' \
            --set 'server.agent.privateTokenFrom.key=token-key')

        local actual=$(echo "$object" | env_entry VARNISH_CONTROLLER_PRIVATE_TOKEN)
        [ "${actual}" == '{"name":"VARNISH_CONTROLLER_PRIVATE_TOKEN","valueFrom":{"secretKeyRef":{"name":"my-secret","key":"token-key"}}}' ]

        local actual=$(echo "$object" | secret_names)
        [ "${actual}" == "" ]

        local actual=$(echo "$object" |
            yq -r "select(.kind == \"${kind}\") | .spec.template.metadata.annotations.\"${CHECKSUM}\"" |
            tee -a /dev/stderr)
        [ "${actual}" == "null" ]
    done
}

@test "credentials: both forms fail" {
    cd "$(chart_dir)"

    run helm template \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.privateToken=t' \
        --set 'server.agent.privateTokenFrom.name=my-secret' \
        --set 'server.agent.privateTokenFrom.key=token-key' \
        --namespace default \
        .
    [ "$status" -ne 0 ]
    [[ "$output" == *"Only one of 'server.agent.privateToken' and 'server.agent.privateTokenFrom' can be set"* ]]
}

@test "credentials: privateTokenFrom needs name and key" {
    cd "$(chart_dir)"

    for field in name key; do
        run helm template \
            --set 'server.agent.enabled=true' \
            --set "server.agent.privateTokenFrom.${field}=something" \
            --namespace default \
            .
        [ "$status" -ne 0 ]
        [[ "$output" == *"'server.agent.privateTokenFrom' needs both 'name' and 'key'"* ]]
    done
}

@test "credentials: vcli password plain value goes through the Secret" {
    cd "$(chart_dir)"

    for kind in Deployment StatefulSet DaemonSet; do
        local object=$(render \
            --set "server.kind=${kind}" \
            --set 'server.agent.autoRemove.method=vcli' \
            --set 'server.agent.autoRemove.vcli.password=S3CR3T-PASS')

        local actual=$(echo "$object" | leaks S3CR3T-PASS)
        [ "${actual}" == "0" ]

        local actual=$(echo "$object" | env_entry VARNISH_CONTROLLER_CLI_PASSWORD)
        [ "${actual}" == '{"name":"VARNISH_CONTROLLER_CLI_PASSWORD","valueFrom":{"secretKeyRef":{"name":"'"${CREDENTIALS_SECRET}"'","key":"vcli-password"}}}' ]

        local actual=$(echo "$object" | credentials_secret '.data."vcli-password" | @base64d')
        [ "${actual}" == "S3CR3T-PASS" ]

        local actual=$(echo "$object" | credentials_secret '.data | keys')
        [ "${actual}" == '["vcli-password"]' ]
    done
}

@test "credentials: both plain values share one Secret" {
    cd "$(chart_dir)"

    local object=$(render \
        --set 'server.agent.privateToken=S3CR3T-TOKEN' \
        --set 'server.agent.autoRemove.method=vcli' \
        --set 'server.agent.autoRemove.vcli.password=S3CR3T-PASS')

    local actual=$(echo "$object" | credentials_secret '.data | keys')
    [ "${actual}" == '["private-token","vcli-password"]' ]

    local actual=$(echo "$object" | secret_names)
    [ "${actual}" == "${CREDENTIALS_SECRET}" ]

    local actual=$(echo "$object" | leaks S3CR3T-TOKEN)
    [ "${actual}" == "0" ]

    local actual=$(echo "$object" | leaks S3CR3T-PASS)
    [ "${actual}" == "0" ]
}

@test "credentials: no Secret when nothing is set" {
    cd "$(chart_dir)"

    for flags in \
        'server.agent.enabled=false' \
        'server.agent.enabled=true' \
        'server.agent.enabled=true,server.agent.autoRemove.method=vcli'; do
        local object=$(render --set "${flags}")

        local actual=$(echo "$object" | secret_names)
        [ "${actual}" == "" ]

        local actual=$(echo "$object" | grep -c 'agent-credentials' || true)
        [ "${actual}" == "0" ]

        local actual=$(echo "$object" | env_entry VARNISH_CONTROLLER_PRIVATE_TOKEN)
        [ "${actual}" == "" ]
    done
}

@test "credentials: no Secret for unused values" {
    cd "$(chart_dir)"

    # No agent container to read the token
    local object=$(render \
        --set 'server.agent.enabled=false' \
        --set 'server.agent.privateToken=S3CR3T-TOKEN')

    local actual=$(echo "$object" | secret_names)
    [ "${actual}" == "" ]

    local actual=$(echo "$object" | grep -c -e 'S3CR3T-TOKEN' -e 'agent-credentials' || true)
    [ "${actual}" == "0" ]

    # No vcli container to read the password
    local object=$(render \
        --set 'server.agent.autoRemove.method=none' \
        --set 'server.agent.autoRemove.vcli.password=S3CR3T-PASS')

    local actual=$(echo "$object" | secret_names)
    [ "${actual}" == "" ]

    local actual=$(echo "$object" | grep -c -e 'S3CR3T-PASS' -e 'agent-credentials' || true)
    [ "${actual}" == "0" ]
}

@test "credentials: a changed plain value changes the Pod checksum" {
    cd "$(chart_dir)"

    for kind in Deployment StatefulSet DaemonSet; do
        local first=$(render \
            --set "server.kind=${kind}" \
            --set 'server.agent.privateToken=a' |
            yq -r "select(.kind == \"${kind}\") | .spec.template.metadata.annotations.\"${CHECKSUM}\"" |
            tee -a /dev/stderr)
        [[ "${first}" =~ ^[0-9a-f]{64}$ ]]

        local second=$(render \
            --set "server.kind=${kind}" \
            --set 'server.agent.privateToken=b' |
            yq -r "select(.kind == \"${kind}\") | .spec.template.metadata.annotations.\"${CHECKSUM}\"" |
            tee -a /dev/stderr)
        [[ "${second}" =~ ^[0-9a-f]{64}$ ]]

        [ "${first}" != "${second}" ]
    done

    for field in 'privateToken' 'autoRemove.vcli.password'; do
        local first=$(render \
            --set 'server.agent.autoRemove.method=vcli' \
            --set "server.agent.${field}=a" |
            yq -r "select(.kind == \"Deployment\") | .spec.template.metadata.annotations.\"${CHECKSUM}\"" |
            tee -a /dev/stderr)
        local second=$(render \
            --set 'server.agent.autoRemove.method=vcli' \
            --set "server.agent.${field}=b" |
            yq -r "select(.kind == \"Deployment\") | .spec.template.metadata.annotations.\"${CHECKSUM}\"" |
            tee -a /dev/stderr)
        [[ "${first}" =~ ^[0-9a-f]{64}$ ]]
        [[ "${second}" =~ ^[0-9a-f]{64}$ ]]
        [ "${first}" != "${second}" ]
    done
}

@test "credentials: the checksum stays out of volumeClaimTemplates" {
    cd "$(chart_dir)"

    local object=$(render \
        --set 'server.kind=StatefulSet' \
        --set 'server.agent.persistence.enabled=true' \
        --set 'server.agent.privateToken=S3CR3T-TOKEN')

    local actual=$(echo "$object" |
        yq -r 'select(.kind == "StatefulSet") | .spec.volumeClaimTemplates | length' |
        tee -a /dev/stderr)
    [ "${actual}" -ge 1 ]

    local actual=$(echo "$object" |
        yq -r -o=json -I=0 'select(.kind == "StatefulSet") | .spec.volumeClaimTemplates' |
        tee -a /dev/stderr | grep -c -e 'checksum' -e 'agent-credentials' || true)
    [ "${actual}" == "0" ]
}

@test "credentials: values with YAML-special characters round-trip" {
    cd "$(chart_dir)"

    local object=$(render \
        --set-string 'server.agent.privateToken=a"b: c#d' \
        --set 'server.agent.autoRemove.method=vcli' \
        --set-string 'server.agent.autoRemove.vcli.password=it'"'"'s "p": w#')

    local actual=$(echo "$object" | credentials_secret '.data."private-token" | @base64d')
    [ "${actual}" == 'a"b: c#d' ]

    local actual=$(echo "$object" | credentials_secret '.data."vcli-password" | @base64d')
    [ "${actual}" == 'it'"'"'s "p": w#' ]
}

@test "credentials: numeric values are stored as their string" {
    cd "$(chart_dir)"

    local object=$(render \
        --set 'server.agent.privateToken=123456' \
        --set 'server.agent.autoRemove.method=vcli' \
        --set 'server.agent.autoRemove.vcli.password=654321')

    local actual=$(echo "$object" | credentials_secret '.data."private-token" | @base64d')
    [ "${actual}" == '123456' ]

    local actual=$(echo "$object" | credentials_secret '.data."vcli-password" | @base64d')
    [ "${actual}" == '654321' ]
}

# Kubernetes limits the name part of an annotation key (after the "/") to 63
# characters, and Helm limits a release name to 53.
@test "credentials: the checksum key is valid with the longest release name" {
    cd "$(chart_dir)"

    local release=$(printf 'a%.0s' $(seq 53))
    local actual=$( (helm template "${release}" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.privateToken=S3CR3T-TOKEN' \
        --namespace default \
        . || render_failed) |
        yq -r 'select(.kind == "Deployment") | .spec.template.metadata.annotations | keys | .[]' |
        tee -a /dev/stderr)

    [ "${actual}" == "checksum/${release}-agent" ]

    local name=${actual#checksum/}
    [ "${#name}" -le 63 ]
}
