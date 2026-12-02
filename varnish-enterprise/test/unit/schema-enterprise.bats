#!/usr/bin/env bats

load _helpers

@test "Schema: accepts shutdown_delay" {
  schema_accepts --set server.delayedShutdown.method=shutdown_delay --set server.terminationGracePeriodSeconds=120
}

@test "Schema: accepts fractional shutdownDelay seconds" {
  local values="${BATS_TEST_TMPDIR}/values.yaml"
  printf 'server:\n  terminationGracePeriodSeconds: 30\n  delayedShutdown:\n    method: shutdown_delay\n    shutdownDelay:\n      seconds: 2.5\n' > "${values}"
  schema_accepts -f "${values}"
}

@test "Schema: rejects server.agent.licenseSecret from older values.yaml, even null" {
  local values="${BATS_TEST_TMPDIR}/values.yaml"
  printf 'server:\n  agent:\n    licenseSecret:\n' > "${values}"
  schema_rejects "additional properties 'licenseSecret' not allowed" -f "${values}"
  schema_rejects "additional properties 'licenseSecret' not allowed" --set server.agent.licenseSecret=x
}

@test "Schema: rejects a numeric mse4 storageSize" {
  schema_rejects "at '/server/mse4/persistence/storageSize'" --set server.mse4.persistence.storageSize=10
}

@test "Schema: rejects the removed MSE3 server.mse key" {
  schema_rejects "additional properties 'mse' not allowed" --set server.mse.enabled=true
}

@test "Schema: rejects unknown cluster keys" {
  schema_rejects "additional properties 'primary' not allowed" --set cluster.primary=1
}

@test "Schema: cluster.primaries and fallback are integers or null" {
  schema_accepts --set cluster.enabled=true --set cluster.primaries=2 --set cluster.fallback=0
  schema_accepts --set cluster.enabled=true --set cluster.primaries=null --set cluster.fallback=null
  schema_rejects "at '/cluster/primaries'" --set cluster.enabled=true --set-string cluster.primaries=2
  schema_rejects "at '/cluster/primaries'" --set cluster.enabled=true --set cluster.primaries=
  schema_rejects "at '/cluster/fallback'" --set cluster.enabled=true --set-string cluster.fallback=1
}

@test "Schema: rejects invalid cluster values" {
  for args in \
    "--set cluster.primaries=0" \
    "--set cluster.primaries=-1" \
    "--set cluster.primaries=abc" \
    "--set-json cluster.primaries=2.5" \
    "--set cluster.fallback=-1" \
    "--set cluster.fallback=abc" \
    "--set cluster.trace=yes"; do
    echo "${args}" >&2
    schema_rejects "at '/cluster/" --set cluster.enabled=true ${args}
  done
}

@test "Schema: global.natsServer.internal.enabled accepts the varnish-controller '-'" {
  schema_accepts --set server.agent.enabled=true --set global.natsServer.internal.enabled=-
  [[ "$output" == *"varnish-controller-nats.default.svc.cluster.local:4222"* ]]
  schema_rejects "at '/global/natsServer/internal/enabled'" --set global.natsServer.internal.enabled=yes
}

@test "Schema: rejects unknown agent keys" {
  schema_rejects "additional properties 'enable' not allowed" --set server.agent.enable=true
}

@test "Schema: vcli credentials are strings" {
  schema_accepts --set server.agent.enabled=true \
    --set server.agent.autoRemove.method=vcli --set-string server.agent.autoRemove.vcli.username=1000 \
    --set-string server.agent.autoRemove.vcli.password=0123 --set server.agent.autoRemove.vcli.internal.enabled=false \
    --set server.agent.autoRemove.vcli.externalAddress=https://c.example
  [[ "$output" == *'value: "0123"'* ]]
  [[ "$output" == *'value: "1000"'* ]]
  # a YAML number would be rendered differently (0123 is octal 83)
  schema_rejects "at '/server/agent/autoRemove/vcli/password'" --set server.agent.autoRemove.vcli.password=123456
  schema_rejects "at '/server/agent/autoRemove/vcli/username'" --set server.agent.autoRemove.vcli.username=1000
}

@test "Schema: agent storageSize accepts Kubernetes quantities" {
  schema_accepts --set server.agent.persistence.storageSize=0.5Gi
  schema_accepts --set server.agent.persistence.storageSize=1e9
  schema_accepts --set server.agent.persistence.storageSize=
  schema_rejects "at '/server/agent/persistence/storageSize'" --set server.agent.persistence.storageSize=lots
}

@test "Schema: rejects the removed agent keys" {
  local key
  for key in logLevel=info privateToken=x 'tags={a}' location.latitude=1 useReleaseName=true; do
    schema_rejects "additional properties '${key%%[.=]*}' not allowed" --set "server.agent.${key}"
  done
}

@test "Schema: rejects the removed vcli.internal location keys" {
  local key
  for key in namespace releaseName clusterDomain; do
    schema_rejects "additional properties '${key}' not allowed" --set "server.agent.autoRemove.vcli.internal.${key}=x"
  done
}

@test "Schema: rejects the removed server.mse4.configFile" {
  schema_rejects "additional properties 'configFile' not allowed" --set server.mse4.configFile=x
}

@test "Schema: rejects the removed server.mse4.memoryTarget" {
  schema_rejects "additional properties 'memoryTarget' not allowed" --set server.mse4.memoryTarget=80%
}

@test "Schema: rejects the removed server.mse4.persistence.mountPath" {
  schema_rejects "additional properties 'mountPath' not allowed" --set server.mse4.persistence.mountPath=/data1/mse4
}

@test "Schema: null still unsets agent keys with a non-null default" {
  schema_accepts --set server.agent.enabled=true --set server.agent.extraArgs=null \
    --set server.agent.autoRemove.vcli.passwordFrom=null
}

@test "Schema: licenseSecret is a string, null unsets it" {
  schema_accepts --set server.licenseSecret=null
  [[ "$output" != *"varnish-license-volume"* ]]
  schema_rejects "at '/server/licenseSecret'" --set server.licenseSecret=true
}

@test "Schema: persistence accessModes need at least one valid mode" {
  local p
  for p in server.mse4.persistence server.agent.persistence; do
    schema_rejects "at '/${p//.//}/accessModes'" --set-json "${p}.accessModes=[]"
    schema_rejects "at '/${p//.//}/accessModes/0'" --set "${p}.accessModes={ReadWriteonce}"
    schema_accepts --set "${p}.accessModes={ReadWriteMany}"
  done
}

@test "Schema: agent extraArgs numbers from values files render as integers" {
  local values="${BATS_TEST_TMPDIR}/values.yaml"
  printf 'server:\n  agent:\n    enabled: true\n    extraArgs: ["-n", 1000000]\n' > "${values}"
  schema_accepts -f "${values}"
  [[ "$output" == *'- "1000000"'* ]]
}

@test "Schema: PersistentVolumeClaim label and annotation values are strings" {
  local k
  for k in server.mse4.persistence.labels server.mse4.persistence.annotations \
    server.agent.persistence.labels server.agent.persistence.annotations; do
    schema_rejects "at '/${k//.//}/x'" --set "${k}.x=1"
    schema_accepts --set-string "${k}.x=1"
  done
}
