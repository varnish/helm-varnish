#!/usr/bin/env bats

load _helpers

@test "Ingress/clusterIP: use service port" {
  cd "$(chart_dir)"

  local actual=$((helm template \
    --set 'server.service.http.port=8888' \
    --set 'server.ingress.enabled=true' \
    --set 'server.ingress.hosts[0].host=example.com' \
    --namespace default \
    --show-only templates/ingress.yaml \
    . || render_failed) | tee -a /dev/stderr |
    yq -r '.spec.rules[0].http.paths[0].backend.service.port.number' | tee -a /dev/stderr)

  [ "${actual}" == "8888" ]
}

@test "Ingress/clusterIP: use container port for headless ClusterIP" {
  cd "$(chart_dir)"

  local actual=$((helm template \
    --set 'server.http.port=8080' \
    --set 'server.service.http.port=8888' \
    --set 'server.service.type=ClusterIP' \
    --set 'server.service.clusterIP=None' \
    --set 'server.ingress.enabled=true' \
    --set 'server.ingress.hosts[0].host=example.com' \
    --namespace default \
    --show-only templates/ingress.yaml \
    . || render_failed) | tee -a /dev/stderr |
    yq -r '.spec.rules[0].http.paths[0].backend.service.port.number' | tee -a /dev/stderr)

  [ "${actual}" == "8080" ]
}

@test "Ingress: requires server.http.enabled" {
  cd "$(chart_dir)"

  run helm template \
    --set 'server.http.enabled=false' \
    --set 'server.startupProbe=false' \
    --set 'server.readinessProbe=false' \
    --set 'server.livenessProbe=false' \
    --set 'server.tls.enabled=true' \
    --set 'server.tls.config=frontend = {}' \
    --set 'server.ingress.enabled=true' \
    --set 'server.ingress.hosts[0].host=example.com' \
    --namespace default \
    --show-only templates/ingress.yaml \
    .
  echo "${output}" >&2
  [ "${status}" -ne 0 ]
  [[ "${output}" == *"HTTP must be enabled to enable ingress: 'server.http.enabled'"* ]]
}
