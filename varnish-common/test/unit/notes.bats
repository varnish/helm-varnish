#!/usr/bin/env bats

load _helpers

# "helm template" does not render NOTES.txt, and "helm install --dry-run"
# needs a cluster with Helm 3. The text is the named template
# "varnish-common.notes", rendered here through extraManifests.
notes() {
    (helm template rel . --namespace ns1 \
        --values <(printf 'extraManifests:\n  - name: notes\n    data: |\n      notes: {{ include "varnish-common.notes" . | toJson }}\n') \
        --show-only templates/extra.yaml "$@" || render_failed) | yq -r '.notes' | tee -a /dev/stderr
}

@test "notes: ClusterIP shows port-forward" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    local actual=$(notes \
        --set 'server.service.type=ClusterIP' \
        --set 'server.http.podIP=false')
    [[ "$actual" == *"It is exposed by the ClusterIP Service \"rel-${fn}\"."* ]]
    [[ "$actual" == *"kubectl port-forward service/rel-${fn} --namespace ns1 8080:80"* ]]
    [[ "$actual" == *"curl -i http://127.0.0.1:8080/"* ]]
}

@test "notes: default values name a ClusterIP Service, no node port lookup" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    local actual=$(notes)
    [[ "$actual" == *"It is exposed by the ClusterIP Service \"rel-${fn}\"."* ]]
    [[ "$actual" != *"NODE_PORT"* ]]
}

@test "notes: a null or empty Service type is named ClusterIP" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    # service.yaml renders both as a Service without a type, a ClusterIP one.
    local actual=$(notes --set 'server.service.type=null')
    [[ "$actual" == *"It is exposed by the ClusterIP Service \"rel-${fn}\"."* ]]

    local actual=$(notes --set 'server.service.type=')
    [[ "$actual" == *"It is exposed by the ClusterIP Service \"rel-${fn}\"."* ]]
}

@test "notes: ClusterIP with podIP shows the in-cluster URL, no port-forward" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    local actual=$(notes \
        --set 'server.service.type=ClusterIP' \
        --set 'server.http.podIP=true')
    [[ "$actual" == *"curl -i http://rel-${fn}.ns1.svc:80/"* ]]
    [[ "$actual" != *"port-forward service/"* ]]
}

@test "notes: NodePort looks the node port up" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    local actual=$(notes --set 'server.service.type=NodePort')
    [[ "$actual" == *"kubectl get service rel-${fn} --namespace ns1 -o jsonpath='{.spec.ports[?(@.name==\"http\")].nodePort}'"* ]]
    [[ "$actual" == *'case "$NODE_IP" in *:*) NODE_IP="[$NODE_IP]" ;; esac'* ]]
    [[ "$actual" == *'curl -i "http://$NODE_IP:$NODE_PORT/"'* ]]
}

@test "notes: LoadBalancer looks the external IP up" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    local actual=$(notes \
        --set 'server.service.type=LoadBalancer' \
        --set 'server.service.http.port=8080')
    [[ "$actual" == *"kubectl get service rel-${fn} --namespace ns1 -o jsonpath='{.status.loadBalancer.ingress[0].ip}'"* ]]
    [[ "$actual" == *'case "$SERVICE_IP" in *:*) SERVICE_IP="[$SERVICE_IP]" ;; esac'* ]]
    [[ "$actual" == *'curl -i "http://$SERVICE_IP:8080/"'* ]]
}

@test "notes: TLS only uses https" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    local actual=$(notes \
        --set 'server.service.type=ClusterIP' \
        --set 'server.http.enabled=false' \
        --set 'server.tls.enabled=true')
    [[ "$actual" == *"kubectl port-forward service/rel-${fn} --namespace ns1 8443:443"* ]]
    [[ "$actual" == *"curl -ik https://127.0.0.1:8443/"* ]]
}

@test "notes: NodePort with TLS only looks the https node port up" {
    cd "$(chart_dir)"

    local actual=$(notes \
        --set 'server.service.type=NodePort' \
        --set 'server.http.enabled=false' \
        --set 'server.tls.enabled=true')
    [[ "$actual" == *'.spec.ports[?(@.name=="https")].nodePort'* ]]
    [[ "$actual" == *'curl -ik "https://$NODE_IP:$NODE_PORT/"'* ]]
}

@test "notes: headless Service uses the listener port" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    local actual=$(notes \
        --set 'server.service.type=ClusterIP' \
        --set 'server.service.clusterIP=None' \
        --set 'server.http.podIP=false')
    [[ "$actual" == *"kubectl port-forward service/rel-${fn} --namespace ns1 8080:6081"* ]]
}

@test "notes: a Service with only extra ports gets no access command" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    local actual=$(notes \
        --set 'server.service.http.enabled=false' \
        --set 'server.service.extraServices[0].name=x' \
        --set 'server.service.extraServices[0].port=1' \
        --set 'server.service.extraServices[0].targetPort=1')
    [[ "$actual" == *"Service \"rel-${fn}\""* ]]
    [[ "$actual" != *"curl"* ]]
    [[ "$actual" != *"port-forward"* ]]
}

@test "notes: names the workload for each kind" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    for kind in Deployment StatefulSet DaemonSet; do
        local actual=$(notes --set "server.kind=${kind}")
        [[ "$actual" == *"Varnish runs as the ${kind} \"rel-${fn}\" in the namespace \"ns1\""* ]]
        [[ "$actual" == *"kubectl get ${kind,,} rel-${fn} --namespace ns1"* ]]
    done
}

@test "notes: without a Service, only the workload and the documentation" {
    cd "$(chart_dir)"

    local actual=$(notes --set 'server.service.enabled=false')
    [[ "$actual" == *"Varnish runs as"* ]]
    [[ "$actual" == *"Documentation: "* ]]
    [[ "$actual" != *"Service"* ]]
    [[ "$actual" != *"curl"* ]]
    [[ "$actual" != *"helm test"* ]]
}

@test "notes: points to the documentation of the flavor" {
    cd "$(chart_dir)"

    local actual=$(notes)
    if is_enterprise; then
        [[ "$actual" == *"Documentation: https://docs.varnish-software.com/varnish-helm/varnish-enterprise/"* ]]
    else
        [[ "$actual" == *"Documentation: https://github.com/varnish/helm-varnish/blob/main/varnish-cache/README.md"* ]]
    fi
    # varnish.com is not a Varnish Software domain
    [[ "$actual" != *"varnish.com"* ]]
}

@test "notes: NOTES.txt includes the notes" {
    cd "$(chart_dir)"

    grep -q 'include "varnish-common.notes"' templates/NOTES.txt
}

@test "notes: shows helm test when the hook is rendered" {
    cd "$(chart_dir)"

    local actual=$(notes)
    [[ "$actual" == *"once its Pods are ready"* ]]
    [[ "$actual" == *"helm test rel --namespace ns1"* ]]

    local actual=$(notes --set 'server.service.enabled=false')
    [[ "$actual" != *"helm test"* ]]

    local actual=$(notes \
        --set 'server.service.http.enabled=false' \
        --set 'server.service.extraServices[0].name=x' \
        --set 'server.service.extraServices[0].port=1' \
        --set 'server.service.extraServices[0].targetPort=1')
    [[ "$actual" != *"helm test"* ]]
}

@test "notes: NodePort with a Local external traffic policy uses the node of a Varnish Pod" {
    cd "$(chart_dir)"
    local fn=$(chart_name)

    local actual=$(notes --set 'server.service.type=NodePort' --set 'server.service.externalTrafficPolicy=Local')
    [[ "$actual" == *"kubectl get pods --namespace ns1 --selector app.kubernetes.io/name=${fn},app.kubernetes.io/instance=rel --field-selector status.phase=Running -o jsonpath='{.items[0].status.hostIP}'"* ]]
    [[ "$actual" != *"kubectl get nodes"* ]]

    local actual=$(notes --set 'server.service.type=NodePort' --set 'server.service.externalTrafficPolicy=Cluster')
    [[ "$actual" == *"kubectl get nodes -o jsonpath='{.items[0].status.addresses[0].address}'"* ]]
    [[ "$actual" != *"kubectl get pods"* ]]
}
