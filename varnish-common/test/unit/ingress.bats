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

@test "Ingress/tls-only: backend is the https service port" {
  cd "$(chart_dir)"

  local actual=$((helm template \
    --set 'server.http.enabled=false' \
    --set 'server.tls.enabled=true' \
    --set 'server.service.https.port=8443' \
    --set 'server.ingress.enabled=true' \
    --set 'server.ingress.hosts[0].host=example.com' \
    --namespace default \
    --show-only templates/ingress.yaml \
    . || render_failed) | tee -a /dev/stderr |
    yq -r '.spec.rules[0].http.paths[0].backend.service.port.number' | tee -a /dev/stderr)

  [ "${actual}" == "8443" ]
}

@test "Ingress/tls-only: headless uses server.tls.port" {
  cd "$(chart_dir)"

  local actual=$((helm template \
    --set 'server.http.enabled=false' \
    --set 'server.tls.enabled=true' \
    --set 'server.service.https.port=8443' \
    --set 'server.service.type=ClusterIP' \
    --set 'server.service.clusterIP=None' \
    --set 'server.tls.port=6444' \
    --set 'server.ingress.enabled=true' \
    --set 'server.ingress.hosts[0].host=example.com' \
    --namespace default \
    --show-only templates/ingress.yaml \
    . || render_failed) | tee -a /dev/stderr |
    yq -r '.spec.rules[0].http.paths[0].backend.service.port.number' | tee -a /dev/stderr)

  [ "${actual}" == "6444" ]
}

@test "Ingress: fails when the http service port is disabled" {
  cd "$(chart_dir)"

  local actual=$((helm template \
    --set 'server.service.http.enabled=false' \
    --set 'server.tls.enabled=true' \
    --set 'server.service.https.enabled=true' \
    --set 'server.ingress.enabled=true' \
    --set 'server.ingress.hosts[0].host=example.com' \
    --namespace default \
    --show-only templates/ingress.yaml \
    . || true) 2>&1 |
    tee -a /dev/stderr)

  [[ "${actual}" == *"HTTP service must be enabled"* ]]
}

@test "Ingress: apiVersion is networking.k8s.io/v1" {
  cd "$(chart_dir)"

  local object=$((helm template \
    --set 'server.ingress.enabled=true' \
    --set 'server.ingress.hosts[0].host=example.com' \
    --kube-version 1.23.0 \
    --namespace default \
    --show-only templates/ingress.yaml \
    . || render_failed) | tee -a /dev/stderr)

  local actual=$(echo "$object" | yq -r '.apiVersion' | tee -a /dev/stderr)
  [ "${actual}" == "networking.k8s.io/v1" ]

  local actual=$(echo "$object" |
    yq -r -o=json -I=0 '.spec.rules[0].http.paths[0]' | tee -a /dev/stderr)
  [ "${actual}" == "{\"path\":\"/\",\"pathType\":\"Prefix\",\"backend\":{\"service\":{\"name\":\"release-name-$(chart_name)\",\"port\":{\"number\":80}}}}" ]
}
