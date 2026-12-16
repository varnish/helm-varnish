#!/usr/bin/env bats

load _helpers

FIELD_REF='{"valueFrom":{"fieldRef":{"fieldPath":"metadata.name"}}}'
RELEASE_NAME='{"value":"release-name"}'

# Renders the workload of the given kind with the agent and useReleaseName
# enabled. Extra arguments are passed to "helm template".
render_agent() {
    local kind=$1
    shift
    (helm template \
        --set "server.kind=${kind}" \
        --set 'server.agent.enabled=true' \
        --set 'server.agent.useReleaseName=true' \
        "$@" \
        --namespace default \
        --show-only "templates/${kind,,}.yaml" \
        . || render_failed) | tee -a /dev/stderr
}

# Prints one line per VARNISH_CONTROLLER_AGENT_NAME declaration, init
# containers included: "<container> <env entry as JSON, without its name>"
agent_name_envs() {
    yq -r '.spec.template.spec | ((.initContainers // []) + .containers)[] |
        .name as $container |
        .env[]? | select(.name == "VARNISH_CONTROLLER_AGENT_NAME") |
        $container + " " + (del(.name) | to_json(0))' | tee -a /dev/stderr
}

@test "agent name: release name with one replica" {
    cd "$(chart_dir)"

    for kind in Deployment StatefulSet; do
        local actual=$(render_agent "${kind}" --set 'server.replicas=1' | agent_name_envs)
        [ "${actual}" == "init-agent ${RELEASE_NAME}
varnish-enterprise-agent ${RELEASE_NAME}" ]
    done

    local actual=$(render_agent Deployment --set 'server.replicas=2' | agent_name_envs)
    [ "${actual}" == "init-agent ${FIELD_REF}
varnish-enterprise-agent ${FIELD_REF}" ]
}

@test "agent name: Pod name when autoscaling is enabled" {
    cd "$(chart_dir)"

    for kind in Deployment StatefulSet; do
        local object=$(render_agent "${kind}" \
            --set 'server.replicas=1' \
            --set 'server.autoscaling.enabled=true' \
            --set 'server.autoscaling.maxReplicas=5')

        local actual=$(echo "$object" | agent_name_envs)
        [ "${actual}" == "init-agent ${FIELD_REF}
varnish-enterprise-agent ${FIELD_REF}" ]

        # No literal value next to the name, whatever the quoting
        local actual=$(echo "$object" |
            grep -A1 'name: VARNISH_CONTROLLER_AGENT_NAME' | grep -c 'value:' || true)
        [ "${actual}" == "0" ]
    done
}

@test "agent name: Pod name for a DaemonSet" {
    cd "$(chart_dir)"

    local actual=$(render_agent DaemonSet | agent_name_envs)
    [ "${actual}" == "init-agent ${FIELD_REF}
varnish-enterprise-agent ${FIELD_REF}" ]
}

@test "agent name: same value in agent, vcli and init-agent containers" {
    cd "$(chart_dir)"

    local vcli=(--set 'server.agent.autoRemove.method=vcli' --set 'server.agent.autoRemove.vcli.password=x')
    local autoscaling=(--set 'server.autoscaling.enabled=true' --set 'server.autoscaling.maxReplicas=5')

    local actual=$(render_agent Deployment --set 'server.replicas=1' "${vcli[@]}" | agent_name_envs)
    [ "${actual}" == "init-agent ${RELEASE_NAME}
varnish-enterprise-agent ${RELEASE_NAME}
varnish-enterprise-vcli ${RELEASE_NAME}" ]

    local actual=$(render_agent Deployment --set 'server.replicas=1' "${vcli[@]}" "${autoscaling[@]}" |
        agent_name_envs)
    [ "${actual}" == "init-agent ${FIELD_REF}
varnish-enterprise-agent ${FIELD_REF}
varnish-enterprise-vcli ${FIELD_REF}" ]

    # Without init-agent, varnishd reads the agent directory itself
    local actual=$(render_agent Deployment --set 'server.replicas=1' "${vcli[@]}" "${autoscaling[@]}" \
        --set 'server.initAgent.enabled=false' | agent_name_envs)
    [ "${actual}" == "varnish-enterprise ${FIELD_REF}
varnish-enterprise-agent ${FIELD_REF}
varnish-enterprise-vcli ${FIELD_REF}" ]
}
