#!/usr/bin/env bats

load _helpers

@test "Schema: rejects unknown root keys" {
  schema_rejects "additional properties 'sever' not allowed" --set sever.replicas=2
}

@test "Schema: accepts global and enabled" {
  schema_accepts --set global.anything=1 --set enabled=true
}

@test "Schema: renders as a dependency with a condition and parent globals" {
  local name=$(chart_name)
  local version=$(yq -r '.version' "$(chart_dir)/Chart.yaml")
  local parent="${BATS_TEST_TMPDIR}/parent"

  mkdir -p "${parent}/charts"
  cp -rL "$(chart_dir)" "${parent}/charts/${name}"
  cat > "${parent}/Chart.yaml" <<EOT
apiVersion: v2
name: parent
version: 0.1.0
dependencies:
  - name: ${name}
    version: ${version}
    condition: ${name}.enabled
EOT
  cat > "${parent}/values.yaml" <<EOT
${name}:
  enabled: true
global:
  parentOnly: x
  initContainer:
    parentOnly: x
  natsServer:
    parentOnly: x
    internal:
      parentOnly: x
      passwordFrom:
        parentOnly: x
EOT

  run helm template p "${parent}" --namespace default
  echo "$output" >&2
  [ "$status" -eq 0 ]
  [[ "$output" == *"kind: Deployment"* ]]
}

@test "Schema: rejects unknown serviceAccount keys" {
  schema_rejects "additional properties 'crate' not allowed" --set serviceAccount.crate=false
}

@test "Schema: rejects a non-boolean serviceAccount.create" {
  schema_rejects "at '/serviceAccount/create'" --set serviceAccount.create=yes
}

@test "Schema: rejects unknown extraManifests item keys" {
  schema_rejects "at '/extraManifests/0'" --set extraManifests[0].name=a --set extraManifests[0].dat=x
}

@test "Schema: global accepts unknown keys from parent charts" {
  schema_accepts --set global.foo.bar=1
}

@test "Schema: rejects a string global.imagePullSecrets" {
  schema_rejects "at '/global/imagePullSecrets'" --set global.imagePullSecrets=foo
}

@test "Schema: rejects non-object items in Kubernetes object arrays" {
  schema_rejects "at '/server/extraVolumes/0'" --set server.extraVolumes[0]=foo
  schema_rejects "at '/server/tolerations/0'" --set server.tolerations[0]=foo
  schema_rejects "at '/server/topologySpreadConstraints/0'" --set-json 'server.topologySpreadConstraints=[null]'
  schema_rejects "at '/server/extraEnvs/0'" --set server.extraEnvs[0]=foo
}

@test "Schema: rejects malformed global.imagePullSecrets items" {
  schema_rejects "at '/global/imagePullSecrets/0'" --set global.imagePullSecrets[0]=regcred
  schema_rejects "at '/global/imagePullSecrets/0/name'" --set global.imagePullSecrets[0].name=1
}

@test "Schema: accepts global.imagePullSecrets items with a name" {
  schema_accepts --set global.imagePullSecrets[0].name=regcred
  [[ "$output" == *'- name: regcred'* ]]
}

@test "Schema: rejects an unknown server.kind" {
  schema_rejects "at '/server/kind'" --set server.kind=Pod
}

@test "Schema: rejects a non-numeric server.replicas" {
  schema_rejects "at '/server/replicas'" --set-string server.replicas=3
  schema_rejects "at '/server/replicas'" --set server.replicas=-1
  schema_rejects "at '/server/replicas'" --set server.replicas=abc
}

@test "Schema: rejects unknown server.http keys" {
  schema_rejects "additional properties 'prot' not allowed" --set server.http.prot=1
}

@test "Schema: rejects numeric image tags" {
  # YAML turns 8.0 into 8 and 1.10 into 1.1 before the chart sees them, and
  # --set turns 7 into an integer
  schema_rejects "at '/server/image/tag'" --set server.image.tag=7

  local values="${BATS_TEST_TMPDIR}/values.yaml"
  printf 'server:\n  image:\n    tag: 8.0\n' > "${values}"
  schema_rejects "at '/server/image/tag'" -f "${values}"
  printf 'server:\n  image:\n    tag: 7.6\n' > "${values}"
  schema_rejects "at '/server/image/tag'" -f "${values}"
}

@test "Schema: accepts string image tags that look like numbers" {
  # --set only converts integers and booleans, so 7.6 stays a string
  schema_accepts --set server.image.tag=7.6
  [[ "$output" == *'image: "'*':7.6"'* ]]

  schema_accepts --set-string server.image.tag=7
  [[ "$output" == *'image: "'*':7"'* ]]

  local values="${BATS_TEST_TMPDIR}/values.yaml"
  printf 'server:\n  image:\n    tag: "8.0"\n' > "${values}"
  schema_accepts -f "${values}"
  [[ "$output" == *'image: "'*':8.0"'* ]]
}

@test "Templates: numeric image tags render without scientific notation when the schema is skipped" {
  # numbers from values files and --set-json reach the templates as float64
  local values="${BATS_TEST_TMPDIR}/values.yaml"
  printf 'server:\n  image:\n    tag: 20241129\n' > "${values}"
  schema_accepts --skip-schema-validation -f "${values}"
  [[ "$output" == *'image: "'*':20241129"'* ]]

  schema_accepts --skip-schema-validation --set-json server.image.tag=20241129.5
  [[ "$output" == *'image: "'*':20241129.5"'* ]]
  [[ "$output" != *'e+07'* ]]
}

@test "Schema: rejects out-of-range ports" {
  schema_rejects "at '/server/http/port'" --set server.http.port=65536
  schema_rejects "at '/server/http/port'" --set server.http.port=0
  schema_rejects "at '/server/service/http/nodePort'" --set server.service.http.nodePort=0
}

@test "Schema: accepts in-range ports" {
  schema_accepts --set server.http.port=65535
  schema_accepts --set server.http.port=1
}

@test "Schema: rejects string ports" {
  schema_rejects "at '/server/http/port'" --set-string server.http.port=8080
  # leading zeros: containerPort 0010 would be read as octal 8, while varnishd binds 10
  schema_rejects "at '/server/http/port'" --set server.http.port=0010
}

@test "Schema: accepts null on keys without a default" {
  local values="${BATS_TEST_TMPDIR}/values.yaml"
  cat > "${values}" <<EOT
server:
  http:
    hostPort: null
  tls:
    hostPort: null
EOT
  schema_accepts -f "${values}"
}

@test "Schema: rejects a quoted port" {
  local values="${BATS_TEST_TMPDIR}/values.yaml"
  cat > "${values}" <<EOT
server:
  http:
    port: "8080"
EOT
  schema_rejects "at '/server/http/port'" -f "${values}"
}

@test "Schema: extraListens items need a name" {
  schema_rejects "at '/server/extraListens/0'" --set server.extraListens[0].port=8088
}

@test "Schema: extraListens user and group are names" {
  schema_accepts --set 'server.extraListens[0].name=sock' --set 'server.extraListens[0].path=/tmp/a.sock' \
    --set 'server.extraListens[0].user=www' --set 'server.extraListens[0].group=www' --set 'server.extraListens[0].mode=0700'
  [[ "$output" == *"sock=/tmp/a.sock,user=www,group=www,mode=0700"* ]]
  # varnishd resolves names only: a numeric id fails at startup
  schema_rejects "at '/server/extraListens/0/user'" --set 'server.extraListens[0].name=sock' \
    --set 'server.extraListens[0].path=/tmp/a.sock' --set 'server.extraListens[0].user=1000'
  schema_rejects "at '/server/extraListens/0/group'" --set 'server.extraListens[0].name=sock' \
    --set 'server.extraListens[0].path=/tmp/a.sock' --set 'server.extraListens[0].group=1000'
}

@test "Schema: accepts fractional seconds" {
  local values="${BATS_TEST_TMPDIR}/values.yaml"
  printf 'server:\n  terminationGracePeriodSeconds: 30\n  delayedShutdown:\n    method: sleep\n    sleep:\n      seconds: 2.5\n' > "${values}"
  schema_accepts -f "${values}"
}

@test "Schema: accepts a null nodePort on an extra service" {
  local values="${BATS_TEST_TMPDIR}/values.yaml"
  printf 'server:\n  service:\n    extraServices:\n      - name: foo\n        targetPort: 8080\n        port: 8080\n        nodePort: null\n' > "${values}"
  schema_accepts -f "${values}"
  [[ "$output" != *"nodePort"* ]]
}

@test "Schema: rejects an unknown delayedShutdown.method" {
  schema_rejects "at '/server/delayedShutdown/method'" --set server.delayedShutdown.method=wait
}

@test "Schema: rejects the removed server.vclConfigPath" {
  schema_rejects "additional properties 'vclConfigPath' not allowed" --set server.vclConfigPath=x
}

@test "Schema: rejects the removed server.vclConfigs" {
  schema_rejects "additional properties 'vclConfigs' not allowed" --set server.vclConfigs.x=y
}

@test "Schema: rejects the removed server.secret" {
  schema_rejects "additional properties 'secret' not allowed" --set server.secret=x
}

@test "Schema: rejects the removed server.secretFrom" {
  schema_rejects "additional properties 'secretFrom' not allowed" --set server.secretFrom.name=x
}

@test "Schema: rejects the removed server.secretFile" {
  schema_rejects "additional properties 'secretFile' not allowed" --set server.secretFile=x
}

@test "Schema: rejects the removed server.admin" {
  schema_rejects "additional properties 'admin' not allowed" --set server.admin.port=1
}

@test "Schema: rejects the removed server.workDir" {
  schema_rejects "additional properties 'workDir' not allowed" --set server.workDir=x
}

@test "Schema: rejects the removed server.vclConfigFile" {
  schema_rejects "additional properties 'vclConfigFile' not allowed" --set server.vclConfigFile=x
}

@test "Schema: rejects the removed server.cmdfileConfig" {
  schema_rejects "additional properties 'cmdfileConfig' not allowed" --set server.cmdfileConfig=x
}

@test "Schema: rejects the removed server.cmdfileConfigFile" {
  schema_rejects "additional properties 'cmdfileConfigFile' not allowed" --set server.cmdfileConfigFile=x
}

@test "Schema: rejects the removed server.cmdfileConfigPath" {
  schema_rejects "additional properties 'cmdfileConfigPath' not allowed" --set server.cmdfileConfigPath=x
}

@test "Schema: rejects the removed server.delayedHaltSeconds" {
  schema_rejects "additional properties 'delayedHaltSeconds' not allowed" --set server.delayedHaltSeconds=120
}

@test "Schema: rejects the removed server.service.http.enabled" {
  schema_rejects "additional properties 'enabled' not allowed" --set server.service.http.enabled=false
}

@test "Schema: rejects the removed server.service.https.enabled" {
  schema_rejects "additional properties 'enabled' not allowed" --set server.service.https.enabled=true
}

@test "Schema: rejects the removed server.tls.configFile" {
  schema_rejects "additional properties 'configFile' not allowed" --set server.tls.configFile=x
}

@test "Schema: rejects the removed server.ttl" {
  schema_rejects "additional properties 'ttl' not allowed" --set server.ttl=120
}

@test "Schema: rejects the removed server.threadTimeout" {
  schema_rejects "additional properties 'threadTimeout' not allowed" --set server.threadTimeout=120
}

@test "Schema: vcls routes need vclContent" {
  schema_rejects "at '/server/vcls/routes/0'" --set server.vcls.routes[0].name=a
}

@test "Schema: rejects invalid include filenames" {
  # Helm 4 reports a wrong location for propertyNames errors, so match the
  # error itself.
  schema_rejects "invalid propertyName 'sub!helpers.vcl'" --set "server.vcls.routes[0].vclContent=vcl 4.1;" --set "server.vcls.includes.sub!helpers\\.vcl=x"
}

@test "Schema: rejects unknown server.vcls keys" {
  schema_rejects "additional properties 'route' not allowed" --set server.vcls.route=x
}

@test "Schema: rejects a list global.labels" {
  schema_rejects "at '/global/labels'" --set global.labels[0]=a
}

@test "Schema: accepts arbitrary keys in passthrough objects" {
  schema_accepts --set server.resources.ignore-this=1 --set server.securityContext.foo=bar
}

@test "Schema: probes can be disabled with false" {
  schema_accepts --set server.varnishncsa.enabled=false \
    --set server.readinessProbe=false --set server.livenessProbe=false --set server.startupProbe=false
  run ! grep -qE '^ *(readiness|liveness|startup)Probe:' <<< "$output"
}

@test "Schema: rejects a true probe and a false httpGet" {
  schema_rejects "at '/server/livenessProbe'" --set server.livenessProbe=true
  schema_rejects "at '/server/livenessProbe/httpGet'" --set server.livenessProbe.httpGet=false
}

@test "Schema: affinity can be disabled with false" {
  schema_accepts --set server.affinity=false
  run ! grep -q 'affinity:' <<< "$output"
  schema_rejects "at '/server/affinity'" --set server.affinity=true
  schema_rejects "at '/server/affinity'" --set 'server.affinity=podAntiAffinity: {}'
}

@test "Schema: topologySpreadConstraints accepts a list of objects only" {
  schema_accepts --set 'server.topologySpreadConstraints[0].maxSkew=1' \
    --set 'server.topologySpreadConstraints[0].topologyKey=topology.kubernetes.io/zone' \
    --set 'server.topologySpreadConstraints[0].whenUnsatisfiable=DoNotSchedule'
  schema_rejects "at '/server/topologySpreadConstraints'" --set 'server.topologySpreadConstraints=- maxSkew: 1'
  schema_rejects "at '/server/topologySpreadConstraints/0'" --set-json 'server.topologySpreadConstraints=["a"]'
  schema_rejects "at '/server/topologySpreadConstraints'" --set server.topologySpreadConstraints.maxSkew=1
}

@test "Schema: rejects an empty-string probe or httpGet" {
  schema_rejects "at '/server/livenessProbe'" --set server.livenessProbe=
  schema_rejects "at '/server/livenessProbe/httpGet'" --set server.livenessProbe.httpGet=
}

@test "Schema: rejects a numeric probe" {
  schema_rejects "at '/server/livenessProbe'" --set server.livenessProbe=5
}

@test "Schema: rejects unknown server.service keys" {
  schema_rejects "additional properties 'tpye' not allowed" --set server.service.tpye=NodePort
}

@test "Schema: rejects object ingress paths" {
  schema_rejects "at '/server/ingress/hosts/0/paths/0'" --set server.ingress.hosts[0].host=a --set server.ingress.hosts[0].paths[0].path=/
}

@test "Schema: autoscaling.minReplicas accepts integers and null only" {
  schema_accepts --set server.autoscaling.minReplicas=null
  schema_accepts --set server.autoscaling.minReplicas=0
  schema_rejects "at '/server/autoscaling/minReplicas'" --set server.autoscaling.minReplicas=-
  schema_rejects "at '/server/autoscaling/minReplicas'" --set server.autoscaling.minReplicas=auto
}

@test "Schema: pdb accepts integers and percentages" {
  schema_accepts --set server.pdb.enabled=true --set server.pdb.minAvailable=50%
}

@test "Schema: extraServices targetPort accepts a port name" {
  schema_accepts --set 'server.extraListens[0].name=proxy' --set 'server.extraListens[0].port=8088' \
    --set 'server.service.extraServices[0].name=proxy' --set 'server.service.extraServices[0].targetPort=extra-proxy' \
    --set 'server.service.extraServices[0].port=8088'
  schema_accepts --set 'server.service.extraServices[0].name=proxy' --set 'server.service.extraServices[0].targetPort=8088' \
    --set 'server.service.extraServices[0].port=8088'
  schema_rejects "at '/server/service/extraServices/0/targetPort'" \
    --set 'server.service.extraServices[0].name=proxy' --set 'server.service.extraServices[0].targetPort=Extra_Proxy'
  # an all-digit string is neither a port number nor a name
  schema_rejects "at '/server/service/extraServices/0/targetPort'" \
    --set 'server.service.extraServices[0].name=proxy' --set-string 'server.service.extraServices[0].targetPort=8088' \
    --set 'server.service.extraServices[0].port=8088'
  schema_rejects "at '/server/service/extraServices/0/targetPort'" \
    --set 'server.service.extraServices[0].name=proxy' --set 'server.service.extraServices[0].targetPort=65536' \
    --set 'server.service.extraServices[0].port=8088'
}

@test "Schema: autoscaling behavior is an object, metrics an array" {
  schema_rejects "at '/server/autoscaling/behavior'" --set 'server.autoscaling.behavior=scaleDown: {}'
  schema_rejects "at '/server/autoscaling/metrics'" --set 'server.autoscaling.metrics=- type: Resource'
}

@test "Schema: rejects unknown varnishncsa keys" {
  schema_rejects "additional properties 'extraArg' not allowed" --set server.varnishncsa.extraArg=x
}

@test "Schema: rejects the removed varnishncsa image, securityContext and probes" {
  schema_rejects "additional properties 'image' not allowed" --set server.varnishncsa.image.tag=-
  schema_rejects "additional properties 'securityContext' not allowed" --set server.varnishncsa.securityContext.runAsUser=1000
  schema_rejects "additional properties 'startupProbe' not allowed" --set server.varnishncsa.startupProbe.periodSeconds=5
  schema_rejects "additional properties 'readinessProbe' not allowed" --set server.varnishncsa.readinessProbe=false
  schema_rejects "additional properties 'livenessProbe' not allowed" --set server.varnishncsa.livenessProbe=false
}

@test "Schema: accepts a list varnishncsa.extraEnvs" {
  schema_accepts --set server.varnishncsa.extraEnvs[0].name=A --set server.varnishncsa.extraEnvs[0].value=b
}

@test "Schema: rejects the removed server.otel.image" {
  schema_rejects "additional properties 'image' not allowed" --set server.otel.image.tag=-
}

@test "Schema: rejects the removed server labels and annotations" {
  local key
  for key in labels annotations podLabels podAnnotations; do
    schema_rejects "additional properties '${key}' not allowed" --set "server.${key}.foo=bar"
  done
}

@test "Schema: rejects the removed server.initAgent" {
  schema_rejects "additional properties 'initAgent' not allowed" --set server.initAgent.enabled=false
}

@test "Schema: rejects unknown otel keys" {
  schema_rejects "additional properties 'envs' not allowed" --set server.otel.envs.A=b
}

@test "Schema: rejects unknown server keys" {
  schema_rejects "additional properties 'replicsa' not allowed" --set server.replicsa=2
}

@test "Schema: rejects the misspelled server.hostNetworking from older values.yaml" {
  schema_rejects "additional properties 'hostNetworking' not allowed" --set server.hostNetworking=false
}

@test "Schema: server.vcls cannot be nulled" {
  schema_rejects "missing property 'vcls'" --set server.vcls=null
}

@test "Schema: values.yaml is generated" {
  run head -n 2 "$(chart_dir)/values.yaml"
  [ "${lines[0]}" = "---" ]
  [[ "${lines[1]}" == "# Generated from varnish-common/schema/values.schema.yaml by generate.py. Do not edit." ]]
}

@test "Schema: uncommented examples pass the schema" {
  local values="${BATS_TEST_TMPDIR}/values.yaml"
  # Uncomment every `#key:` line, and the commented lines indented deeper that follow it.
  awk '
    function indent(l) { match(l, /^ */); return RLENGTH }
    {
      if (match($0, /^ *#[A-Za-z][A-Za-z0-9]*:/)) {
        n = indent($0); active = 1; sub(/#/, ""); print; next
      }
      if (active && match($0, /^ *#/) && indent($0) > n) { sub(/#/, ""); print; next }
      active = 0; print
    }' "$(chart_dir)/values.yaml" > "${values}"
  schema_accepts -f "${values}"
}

@test "Schema: terminationGracePeriodSeconds accepts null and 0, rejects negative numbers" {
  schema_accepts --set server.terminationGracePeriodSeconds=null
  schema_accepts --set server.terminationGracePeriodSeconds=0
  schema_rejects "at '/server/terminationGracePeriodSeconds'" --set server.terminationGracePeriodSeconds=-1
}

@test "Schema: rejects null networkPolicy rules and ingress.tls items" {
  # a sparse --set index makes Helm insert a null item; a null rule would allow all traffic
  schema_rejects "at '/server/networkPolicy/extraIngress/0'" --set server.networkPolicy.enabled=true \
    --set server.networkPolicy.allowIngress=false --set 'server.networkPolicy.extraIngress[1].ports[0].port=80'
  schema_rejects "at '/server/networkPolicy/extraEgress/0'" --set server.networkPolicy.enabled=true \
    --set server.networkPolicy.allowEgress=false --set 'server.networkPolicy.extraEgress[1].ports[0].port=80'
  schema_rejects "at '/server/ingress/tls/0'" --set server.ingress.enabled=true \
    --set 'server.ingress.tls[1].secretName=a'
  # a null global.podSecurityContext still unsets the default
  schema_accepts --set global.podSecurityContext=null
  [[ "$output" != *"fsGroup"* ]]
}

@test "Schema: rejects null list item fields" {
  schema_rejects "at '/server/vcls/routes/0/hostnames'" \
    --set 'server.vcls.routes[0].vclContent=x' --set 'server.vcls.routes[0].hostnames=null'
  schema_rejects "at '/server/vcls/routes/0/name'" \
    --set 'server.vcls.routes[0].vclContent=x' --set 'server.vcls.routes[0].name=null'
  schema_rejects "at '/server/ingress/hosts/0/paths'" \
    --set 'server.ingress.hosts[0].host=a' --set 'server.ingress.hosts[0].paths=null'
  schema_rejects "at '/extraManifests/0/checksum'" \
    --set 'extraManifests[0].data.kind=ConfigMap' --set 'extraManifests[0].checksum=null'
}

@test "Schema: null still unsets keys with a non-null default" {
  schema_accepts --set global.imagePullSecrets=null --set extraManifests=null --set server.vcls.routes=null \
    --set server.varnishncsa.extraArgs=null --set server.extraVolumes=null --set server.resources=null
}

@test "Schema: delayedShutdown seconds are numbers" {
  local s
  for s in 90s '5;reboot' -5; do
    schema_rejects "at '/server/delayedShutdown/mempool/waitSeconds'" --set server.terminationGracePeriodSeconds=100 \
      --set server.delayedShutdown.method=mempool --set "server.delayedShutdown.mempool.waitSeconds=${s}"
  done
  schema_accepts --set server.terminationGracePeriodSeconds=100 --set server.delayedShutdown.method=mempool \
    --set server.delayedShutdown.mempool.pollSeconds=0.5 --set-string server.delayedShutdown.mempool.waitSeconds=5
  [[ "$output" == *"sleep 0.5"* ]]
}

@test "Schema: large integers from values files are not rendered in scientific notation" {
  local values="${BATS_TEST_TMPDIR}/values.yaml"
  cat > "${values}" <<EOT
server:
  terminationGracePeriodSeconds: 2000000
  delayedShutdown:
    method: mempool
    mempool:
      pollSeconds: 1000000
      waitSeconds: 1000000
  parameters:
    workspaceClient: 1000000
  extraEnvs:
    BIG: 1000000
  varnishncsa:
    extraArgs: ["-L", 1000000]
EOT
  schema_accepts -f "${values}"
  [[ "$output" == *"terminationGracePeriodSeconds: 2000000"* ]]
  [[ "$output" == *"sleep 1000000"* ]]
  [[ "$output" == *"workspace_client=1000000"* ]]
  [[ "$output" == *'value: "1000000"'* ]]
  [[ "$output" == *'- "1000000"'* ]]
  [[ "$output" != *"e+06"* ]]
}

@test "Schema: large non-integer numbers from values files are not rendered in scientific notation" {
  local values="${BATS_TEST_TMPDIR}/values.yaml"
  cat > "${values}" <<EOT
server:
  parameters:
    defaultGrace: 1234567.5
  extraEnvs:
    BIG: 1234567.5
EOT
  schema_accepts -f "${values}"
  [[ "$output" == *"default_grace=1234567.5"* ]]
  [[ "$output" == *'value: "1234567.5"'* ]]
  [[ "$output" != *"e+06"* ]]
}

@test "Schema: whole numbers beyond int64 are not wrapped" {
  local values="${BATS_TEST_TMPDIR}/values.yaml"
  cat > "${values}" <<EOT
server:
  extraEnvs:
    HUGE: 1e19
    NEG: -1e19
    EDGE: 999999999999999900
EOT
  schema_accepts -f "${values}"
  [[ "$output" == *'value: "10000000000000000000"'* ]]
  [[ "$output" == *'value: "-10000000000000000000"'* ]]
  [[ "$output" == *'value: "999999999999999900"'* ]]
  [[ "$output" != *"9223372036854775808"* ]]
}

@test "Schema: extraEnvs object values are scalars or valueFrom" {
  local values="${BATS_TEST_TMPDIR}/values.yaml"
  printf 'server:\n  extraEnvs:\n    POD:\n      valueFrom:\n        fieldRef:\n          fieldPath: metadata.name\n' > "${values}"
  schema_accepts -f "${values}"
  [[ "$output" == *'fieldPath: metadata.name'* ]]
  [[ "$output" != *'map['* ]]
  schema_rejects "at '/server/extraEnvs/A'" --set-json 'server.extraEnvs={"A":{"value":"x"}}'
}

@test "Schema: extraEnvs objects accept null to unset a variable from an earlier values file" {
  local base="${BATS_TEST_TMPDIR}/base.yaml" overlay="${BATS_TEST_TMPDIR}/overlay.yaml"
  printf 'server:\n  extraEnvs:\n    KEEP: "1"\n    DROP: "2"\n  varnishncsa:\n    extraEnvs:\n      NCSA_DROP: "3"\n  otel:\n    enabled: true\n    env:\n      OTEL_KEEP: "4"\n      OTEL_DROP: "5"\n' > "${base}"
  printf 'server:\n  extraEnvs:\n    DROP: null\n  varnishncsa:\n    extraEnvs:\n      NCSA_DROP: null\n  otel:\n    env:\n      OTEL_DROP: null\n' > "${overlay}"
  schema_accepts -f "${base}" -f "${overlay}"
  [[ "$output" == *'name: "KEEP"'* ]]
  [[ "$output" == *'name: "OTEL_KEEP"'* ]]
  [[ "$output" != *"DROP"* ]]
}

@test "Schema: parameters accept null to unset a parameter from an earlier values file" {
  local base="${BATS_TEST_TMPDIR}/base.yaml" overlay="${BATS_TEST_TMPDIR}/overlay.yaml"
  printf 'server:\n  parameters:\n    workspaceClient: 64k\n    defaultTtl: 60\n' > "${base}"
  printf 'server:\n  parameters:\n    defaultTtl: null\n' > "${overlay}"
  schema_accepts -f "${base}" -f "${overlay}"
  [[ "$output" == *"workspace_client=64k"* ]]
  [[ "$output" != *"default_ttl"* ]]
}

@test "Schema: parameter arrays only take strings" {
  schema_accepts --set 'server.parameters.feature={+http2,+esi_ignore_https}'
  [[ "$output" == *"feature=+http2,+esi_ignore_https"* ]]
  schema_rejects "at '/server/parameters/feature/0'" --set-json 'server.parameters.feature=[1]'
}

@test "Schema: varnishncsa extraArgs is an array" {
  schema_rejects "at '/server/varnishncsa/extraArgs'" --set server.varnishncsa.extraArgs=--help
  schema_accepts --set-json 'server.varnishncsa.extraArgs=["-F", "%h %r"]'
  [[ "$output" == *"- '%h %r'"* ]]
}

@test "Schema: resources and securityContext are objects" {
  local k
  for k in global.resources server.resources server.varnishncsa.resources global.securityContext server.securityContext; do
    schema_rejects "at '/${k//.//}'" --set "${k}=limits: {}"
  done
  # the server value wins over global, and global still fills in the rest
  schema_accepts --set server.resources.limits.cpu=1 --set global.resources.limits.cpu=2 \
    --set global.resources.requests.memory=1Gi
  [[ "$output" == *"cpu: 1"* ]]
  [[ "$output" == *"memory: 1Gi"* ]]
}

@test "Schema: global labels and annotations are objects" {
  local k
  for k in labels annotations podLabels podAnnotations; do
    schema_rejects "at '/global/${k}'" --set "global.${k}=a: b"
  done
}

@test "Schema: strategy and updateStrategy are objects" {
  schema_rejects "at '/server/strategy'" --set server.strategy=
  schema_rejects "at '/server/updateStrategy'" --set 'server.updateStrategy=type: OnDelete'
}

@test "Schema: nodeSelector is a map of strings, tolerations an array" {
  schema_rejects "at '/server/nodeSelector'" --set 'server.nodeSelector=tier: edge'
  schema_rejects "at '/server/nodeSelector/gpu'" --set server.nodeSelector.gpu=true
  schema_accepts --set-string server.nodeSelector.gpu=true
  schema_rejects "at '/server/tolerations'" --set 'server.tolerations=- key: a'
  schema_accepts --set 'server.tolerations[0].key=a' --set 'server.tolerations[0].operator=Exists'
}

@test "Schema: Service, Ingress and ServiceAccount labels and annotations are objects" {
  local k
  for k in server.service.labels server.service.annotations server.ingress.labels server.ingress.annotations \
    serviceAccount.labels serviceAccount.annotations; do
    schema_rejects "at '/${k//.//}'" --set "${k}=a: b"
  done
  # values are passed as is: literal {{ }} in annotations is not evaluated
  local values="${BATS_TEST_TMPDIR}/values.yaml"
  printf 'server:\n  service:\n    annotations:\n      tmpl: "{{ .Data.x }}"\n' > "${values}"
  schema_accepts -f "${values}" --show-only templates/service.yaml
  [[ "$output" == *"{{ .Data.x }}"* ]]
}

@test "Schema: extraEnvs is an object or an array" {
  schema_rejects "at '/server/extraEnvs'" --set 'server.extraEnvs=- name: A'
  schema_rejects "at '/server/varnishncsa/extraEnvs'" --set 'server.varnishncsa.extraEnvs=- name: A'
  schema_accepts --set server.extraEnvs.A=1
  schema_accepts --set 'server.extraEnvs[0].name=A' --set 'server.extraEnvs[0].value=1'
}

@test "Schema: extraEnvs as a list logs no coalesce warning" {
  schema_accepts --set 'server.extraEnvs[0].name=A' --set 'server.extraEnvs[0].value=1'
  [[ "$output" != *"cannot overwrite table"* ]]
  [[ "$output" == *"name: A"* ]]
  schema_accepts --set server.extraEnvs.B=2
  [[ "$output" == *'name: "B"'* ]]
}

@test "Schema: label and annotation values are strings" {
  local k
  for k in global.labels global.annotations global.podLabels global.podAnnotations \
    server.service.labels server.service.annotations server.ingress.labels server.ingress.annotations \
    serviceAccount.labels serviceAccount.annotations; do
    schema_rejects "at '/${k//.//}/x'" --set "${k}.x=true"
    schema_rejects "at '/${k//.//}/x'" --set "${k}.x=9131"
    schema_accepts --set-string "${k}.x=true"
  done
}
