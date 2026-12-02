# Changelog

`varnish-cache` and `varnish-enterprise` are released together, with the same version. This file covers both charts; entries marked (Enterprise) only apply to `varnish-enterprise`.

## 2.0.0

Values are now validated against `values.schema.json`, and unknown keys are rejected. Remove the keys listed under "Removed" from your values before upgrading.

### Removed

- `server.vclConfigs.<file>` → `server.vcls.includes.<file>`, mounted at `/etc/varnish/vcls/<file>`; load it from `server.vclConfig` with `include "./vcls/<file>";`. A `server.vclConfigs` entry named after the main VCL (`default.vcl`) → `server.vclConfig`.
- `server.vclConfigPath` → none, the main VCL is always `/etc/varnish/default.vcl`.
- `server.vclConfigFile: files/x.vcl` → `helm ... --set-file server.vclConfig=x.vcl`.
- `server.tls.configFile: files/x.cfg` → `helm ... --set-file server.tls.config=x.cfg`.
- (Enterprise) `server.mse4.configFile: files/x.cfg` → `helm ... --set-file server.mse4.config=x.cfg`.
- `server.cmdfileConfig`, `server.cmdfileConfigFile`, `server.cmdfileConfigPath` → `server.vcls.routes` to load one VCL per domain; there is no replacement for arbitrary CLI commands.
- `server.secret`, `server.secretFrom`, `server.secretFile` → none. An init container generates a secret per Pod at `/etc/varnish/shared/secret`, used by varnishd and, in Enterprise when `server.agent.enabled` is true, by the controller agent. Extra containers that need the varnishd CLI mount the `<release>-config-shared` volume at `/etc/varnish/shared` and run `varnishadm -T 127.0.0.1:6082 -S /etc/varnish/shared/secret`. The file is readable by its owner (the varnishd user) and by the Pod's `global.podSecurityContext.fsGroup` (999 by default), so a container running as another user can read it as long as `fsGroup` is set.
- `server.admin.address`, `server.admin.port` → none, the admin interface always listens on `127.0.0.1:6082`.
- `server.workDir` → none, varnishd runs without `-n` and uses its default `/var/lib/varnish/<Pod hostname>`. Tools in the Pod (`kubectl exec`, extra containers mounting the `<release>-varnish-vsm` volume at `/var/lib/varnish`) need no `-n`.
- (Enterprise) `server.mse4.persistence.mountPath` → none, the MSE4 volume is always mounted at `/var/lib/mse4`; use that path in `server.mse4.config`.
- `server.ttl: N` → `server.parameters.defaultTtl: N`.
- `server.threadTimeout: N` → `server.parameters.threadPoolTimeout: N`.
- `server.delayedHaltSeconds: N` → `server.delayedShutdown` with `method: sleep` and `sleep.seconds: N`, plus `server.terminationGracePeriodSeconds` (previously defaulted to N + 60).
- `server.service.http.enabled`, `server.service.https.enabled` → none, the Service exposes `http` if and only if `server.http.enabled` is true, and `https` if and only if `server.tls.enabled` is true.
- `server.varnishncsa.image` → none, varnishncsa always runs `server.image`, as it must match the varnishd version.
- `server.varnishncsa.securityContext` → none, the varnishncsa container gets `global.securityContext`.
- `server.varnishncsa.startupProbe`, `server.varnishncsa.readinessProbe`, `server.varnishncsa.livenessProbe` → none, the varnishncsa container has no probes. They ran a separate `varnishncsa -d -t3`, which only checked that the varnishd shared memory log was readable, not that the logging varnishncsa process was healthy; a varnishncsa that exits is still restarted by Kubernetes.
- `server.otel.image` → none, the OTEL sidecar always runs `server.image`, like varnishncsa. To run `varnish-otel` from another image, add a container to `server.extraContainers`.
- (Enterprise) `server.initAgent` → none, there is no `init-agent` init container. varnishd always loads `/var/lib/varnish-controller/varnish-controller-agent/$(VARNISH_CONTROLLER_AGENT_NAME)/cmds.cli`, as it did with `server.initAgent.enabled: false`. The `/etc/varnish/shared/agent` link no longer exists; read `/var/lib/varnish-controller/varnish-controller-agent/<Pod name>/` instead.
- (Enterprise) `global.initContainer` → none, it only set the image of the `init-agent` container. It is now ignored rather than rejected, since `global` accepts keys from parent charts.
- `server.labels`, `server.annotations` → `global.labels`, `global.annotations`. They apply to the same Deployment, StatefulSet or DaemonSet.
- `server.podLabels`, `server.podAnnotations` → `global.podLabels`, `global.podAnnotations`.
- (Enterprise) `server.agent.logLevel` → `server.agent.extraEnvs` with `VARNISH_CONTROLLER_LOG`. The chart no longer sets it, so the agent uses its own default instead of `debug`; set `VARNISH_CONTROLLER_LOG: debug` to keep the old level.
- (Enterprise) `server.agent.tags: [a, b]` → `server.agent.extraEnvs` with `VARNISH_CONTROLLER_TAGS: a,b`.
- (Enterprise) `server.agent.location.latitude`, `server.agent.location.longitude` → `server.agent.extraEnvs` with `VARNISH_CONTROLLER_LATITUDE`, `VARNISH_CONTROLLER_LONGITUDE`.
- (Enterprise) `server.agent.privateToken` → `server.agent.extraEnvs` with `VARNISH_CONTROLLER_PRIVATE_TOKEN`, preferably read from a Secret with `valueFrom.secretKeyRef`.
- (Enterprise) `server.agent.useReleaseName` → none, the agent name is always the Pod name. An agent that was registered under the release name shows up as a new agent.
- (Enterprise) `server.agent.autoRemove.vcli.internal.namespace`, `releaseName`, `clusterDomain` → `global.natsServer.internal.namespace`, `releaseName`, `clusterDomain`. The VCLI container now finds the APIGW with the same values the agent uses for NATS, so the APIGW and NATS can no longer be in different releases or namespaces.
- (Enterprise) `server.mse.enabled`, `server.mse.memoryTarget`, `server.mse.config`, `server.mse.configFile`, `server.mse.persistence.*` (MSE3) → `server.mse4` (`server.mse4.enabled: true`, `server.mse4.config`, `server.mse4.persistence`). The chart no longer configures MSE3; to run it in memory-only mode, set `server.command` to the chart's command line (see `helm template`) with `-s mse` added.
- (Enterprise) `server.mse4.memoryTarget: X` → `server.parameters.memoryTarget: X`, which renders as `-p memory_target=X`.
- `server.minThreads: N`, `server.maxThreads: M` → `server.parameters.threadPoolMin: N`, `server.parameters.threadPoolMax: M`. The chart no longer sets them by default, so varnishd's defaults (100 and 5000) apply instead of 50 and 1000; set both to keep the old values. Parameters are passed in alphabetical order, so `thread_pool_max` comes before `thread_pool_min`.
- `server.extraArgs` → `server.parameters` for `-p` arguments, `server.extraListens` for `-a` arguments. For any other argument, set `server.command` to the chart's command line (see `helm template`) with the argument added.

### Changed

#### varnishd command line, parameters and VCL

- (Enterprise) With default values, varnishd no longer gets `-s mse` and uses its default storage. Set `server.mse4.enabled: true` to use MSE4.
- `thread_pool_timeout` is no longer set by default. It was 120 (from `server.threadTimeout`); varnishd's default, 300, now applies. Set `server.parameters.threadPoolTimeout: 120` to keep the old value.
- Setting the same parameter twice in `server.parameters` with different spellings (e.g., `threadPoolMin` and `thread_pool_min`) fails rendering. Before, both were passed to varnishd.
- The varnish container no longer gets the `VARNISH_TLS_CFG` environment variable, and in Enterprise no longer gets `MSE4_CONFIG`, `VARNISH_STORAGE_BACKEND` or `MSE_MEMORY_TARGET`. The chart sets the varnishd command line itself, with the TLS and MSE4 settings as arguments, so these variables had no effect. Set them in `server.extraEnvs` if your own scripts need them.
- Array values in `server.parameters` only accept strings.
- `server.extraListens[].user` and `group` only accept names. varnishd does not accept numeric IDs, and the Pod failed to start.
- `null` is rejected in `server.vcls.routes[].name`, `server.vcls.routes[].hostnames`, `server.ingress.hosts[].paths` and `extraManifests[].checksum`. Leave the key out instead.

#### Shutdown

- `server.terminationGracePeriodSeconds` defaults to null instead of `0`, and `0` is now rendered. Before, `0` meant unset; set `null` to keep the Kubernetes default (30 seconds).
- Rendering fails when `server.delayedShutdown.method` is not `none` and `server.terminationGracePeriodSeconds` is unset or not longer than the delay: `sleep.seconds` for `sleep`, `mempool.waitSeconds` for `mempool`, `shutdownDelay.seconds` for `shutdown_delay`. Set the grace period above the delay.
- `server.delayedShutdown.sleep.seconds`, `mempool.pollSeconds`, `mempool.waitSeconds` and (Enterprise) `shutdownDelay.seconds` only accept non-negative numbers, or strings holding one (`"0.5"`). Write `90` instead of `90s`.

#### Replicas, autoscaling and PodDisruptionBudget

- `server.replicas` only accepts integers. A quoted number (`replicas: "3"`) or `--set-string` is rejected.
- `server.autoscaling.minReplicas` defaults to null, which uses `server.replicas` as the HorizontalPodAutoscaler minimum. In Varnish Enterprise, this replaces `"-"`, which is rejected: leave the key out or set null. In Varnish Cache, the default was `1`; set `minReplicas: 1` to keep the old minimum.
- `server.autoscaling.behavior` and `server.autoscaling.metrics` default to `{}` and `[]` instead of `""`, and only accept an object and an array of objects. The template string form is gone: write them as YAML, without the `|`.
- Rendering fails when `server.autoscaling.enabled` is true and `server.kind` is `DaemonSet`. The HorizontalPodAutoscaler could not scale a DaemonSet; set `autoscaling.enabled: false`.
- Rendering fails when `server.autoscaling.enabled` is true and the HorizontalPodAutoscaler minimum is above `server.autoscaling.maxReplicas`, or when the minimum comes from `server.replicas` and is `0`. The API server rejected both.
- `server.pdb.minAvailable` and `server.pdb.maxUnavailable` default to null instead of `""`, and only accept an integer, a percentage from `0%` to `100%`, or null. Replace `""` with null, and quoted numbers with numbers.
- `server.pdb.minAvailable` and `maxUnavailable` reject negative numbers, and rendering fails when both are set, which the API server rejects.

#### Ports, Service, Ingress and NetworkPolicy

- Ports (`server.http.port`, `server.tls.port`, `hostPort`, `nodePort`, `server.extraListens[].port`, the `server.service` ports and (Enterprise) `server.agent.autoRemove.vcli.internal.port`) only accept integers from 1 to 65535. Quoted ports in values files (`port: "8080"`) and `--set-string` are rejected; write `port: 8080` and use `--set`. `server.service.extraServices[].targetPort` also accepts a port name.
- Varnish Cache: `server.service.internalTrafficPolicy` defaults to `""` instead of `Cluster`, like Varnish Enterprise. The field is no longer rendered, and Kubernetes applies its default, `Cluster`.
- `server.service.externalTrafficPolicy` is only rendered when `server.service.type` is `NodePort` or `LoadBalancer`. The API server rejects it for other types.
- Rendering fails when the Service is enabled but neither `server.http.enabled` nor `server.tls.enabled` is true, instead of producing a Service without ports that the API server rejects.
- `null` items are rejected in `server.networkPolicy.extraIngress`, `server.networkPolicy.extraEgress` and `server.ingress.tls`. A null rule most likely allowed all traffic, and a null TLS item failed rendering.

#### Probes

- A `tcpSocket` handler in `server.startupProbe`, `server.readinessProbe` or `server.livenessProbe` is rendered as given. Before, its port was replaced with `server.http.port`; leave `tcpSocket` out to keep that.
- Rendering fails when `server.startupProbe`, `server.readinessProbe` or `server.livenessProbe` has more than one of `exec`, `grpc`, `tcpSocket` and `httpGet`, which the API server rejected. Keep one and set the others to null.
- An empty string is rejected in `server.startupProbe`, `server.readinessProbe` and `server.livenessProbe` and their `httpGet`. Replace `--set server.<probe>=` with `--set server.<probe>=false` to disable a probe, and `--set server.<probe>.httpGet=` with `--set-json 'server.<probe>.httpGet={}'` (or `--set server.<probe>.httpGet.path=/`) to use `httpGet`.

#### Scheduling and rollout

- `server.affinity` defaults to null, which renders the same podAntiAffinity as before (one Pod of the release per node), and only accepts an object, `false` or null. The template string form is gone, and `""` no longer disables affinity: use `false` or `{}`. In `podAffinity` and `podAntiAffinity`, a term without `labelSelector` now selects the Pods of the release, so a custom affinity no longer needs the release name.
- `server.topologySpreadConstraints` only accepts an array of objects. The template string form is gone; a constraint without `labelSelector` already selects the Pods of the release.
- `server.nodeSelector` only accepts a map of strings, and `server.tolerations` an array of objects. The template string form is gone. Pass boolean-looking node labels with `--set-string` or quote them (`gpu: "true"`): Kubernetes only accepts strings.
- `server.strategy` and `server.updateStrategy` only accept objects. The template string form is gone, and `--set server.strategy=` (empty) is rejected: use `--set server.strategy=null` to clear it.

#### Labels, annotations, resources and security contexts

- Label and annotation values must be strings, as in the Kubernetes API: quote `true`, `false` and numbers (e.g., `prometheus.io/port: "9273"`). Before, they rendered unquoted and the API server rejected the object at install time.
- `global.labels`, `global.annotations`, `global.podLabels` and `global.podAnnotations` only accept objects. The template string form, which was ignored when the chart is a subchart, is gone: write the values literally.
- The `labels` and `annotations` of `server.service`, `server.ingress`, `serviceAccount` and (Enterprise) the `server.mse4.persistence` and `server.agent.persistence` PersistentVolumeClaims only accept objects. The template string form is gone: write per-release values (an IAM role ARN, an external-dns hostname) literally in the release's values file.
- Rendering fails when `global.labels` or `global.podLabels` changes a selector label (`app.kubernetes.io/name`, `app.kubernetes.io/instance`), or when `global.podAnnotations` changes a `checksum/...` annotation. Before, a selector label changed through `global.podLabels` made the API server reject the workload, since its Pods no longer matched its selector, and a changed checksum stopped the Pods from restarting on a configuration change. `global.labels` is checked too, so the workload and its Pods keep the same selector labels.
- `global.resources`, `global.securityContext` and the `resources` and `securityContext` of the containers only accept objects. The template string form is gone: write the YAML as an object, without the `|`. A `global` template string was ignored when the chart is a subchart. To drop a key of the `global.securityContext` default, set it to null (`runAsUser: null`).

#### Environment variables and sidecars

- The `extraEnvs` keys and `server.otel.env` only accept an object or an array of objects. The template string form is gone: write the variables as an array, and use `valueFrom.fieldRef` for the namespace or Pod name.
- The `extraEnvs` keys default to null instead of `{}`, like `server.otel.env`, so an array no longer logs `cannot overwrite table with non table`.
- An object value in the object form of `server.extraEnvs` (and the other `extraEnvs`) must be `{valueFrom: ...}`, and is rendered as a `valueFrom` variable. Before, it was rendered as text (`map[valueFrom:...]`).
- `server.varnishncsa.extraArgs` defaults to `[]` instead of `["-c"]`. varnishncsa logs client requests by default, so the output is the same.
- `server.varnishncsa.extraArgs` only accepts an array. The string form was split on spaces, which broke quoted arguments; write `["-F", "%h %r"]` instead of `-F '%h %r'`.
- The varnishncsa and OTEL containers no longer mount the `<release>-config-shared` volume at `/etc/varnish/shared`. It now holds the varnishd secret, which they don't need; add it back with `server.varnishncsa.extraVolumeMounts` if your setup reads that directory.

#### Enterprise: agent, MSE4, cluster and license

- (Enterprise) `server.agent.persistence.enabled` is ignored when `server.agent.enabled` is false: a StatefulSet no longer gets the agent PersistentVolumeClaim, and a Deployment or DaemonSet no longer fails rendering. Since `volumeClaimTemplates` can't change on an existing StatefulSet, turning the agent on or off with persistence enabled now requires deleting the StatefulSet (`kubectl delete statefulset --cascade=orphan`) before upgrading.
- (Enterprise) `server.agent.autoRemove.vcli.username` and `password` only accept strings. Quote numeric credentials in values files (`password: "0123"`) or pass them with `--set-string`. A YAML number was rendered differently from what was written (`0123` became `83`).
- (Enterprise) `server.mse4.persistence.accessModes` and `server.agent.persistence.accessModes` need at least one of `ReadWriteOnce`, `ReadOnlyMany`, `ReadWriteMany` or `ReadWriteOncePod`. The API server rejected a PersistentVolumeClaim without access modes.
- (Enterprise) `cluster.primaries` and `cluster.fallback` only accept integers or null. A quoted number, `--set-string` or `""` is rejected; unset them with null or by leaving them out.
- (Enterprise) `server.licenseSecret` defaults to `""` instead of null.

### Fixed

- (Enterprise) On a Deployment or DaemonSet, `server.agent.persistence.enableWithVolumeName` now overrides `server.agent.persistence.enabled`, as on a StatefulSet. Before, rendering failed when both were set.
- The init container that generates the secret gets `server.resources`, so Pods are accepted in namespaces whose ResourceQuota requires requests or limits.
- (Enterprise) The `mse4-config` init container gets `server.securityContext` and `server.resources`, merged with `global.securityContext` and `global.resources`, like the secret init container.
- An `exec` or `grpc` handler in `server.startupProbe`, `server.readinessProbe` or `server.livenessProbe` is rendered as given, and no longer needs `server.http.enabled`. Before, the chart added a `tcpSocket` handler next to it, and the API server rejected the probe.
- An entry of `server.extraListens` with `path` and no `port` no longer gets a container port without a number, which the API server rejected.
- With `server.networkPolicy.allowIngress` (or `allowEgress`) false and an empty `extraIngress` (or `extraEgress`), the NetworkPolicy renders as valid YAML, and denies all ingress (or egress).
- `httpGet` without `path` in `server.startupProbe`, `server.readinessProbe` or `server.livenessProbe` keeps its other fields (`scheme`, `httpHeaders`) and gets `path: /`. Before, they were dropped.
- A null `exec`, `grpc` or `tcpSocket` in `server.startupProbe`, `server.readinessProbe` or `server.livenessProbe` is treated as unset, so a values file can drop a handler set by another one. Before, the probe was rendered as given, with the null handler.
- Numbers of 1000000 or more from values files are rendered as written (`1000000`, `1234567.5`) instead of in scientific notation (`1e+06`), which varnishd rejected. Only numbers of 1e21 or more, and non-zero numbers below 0.000001, keep the exponent. This applies to `server.parameters`, the object form of the `extraEnvs` keys, `server.varnishncsa.extraArgs`, (Enterprise) `server.agent.extraArgs`, `server.delayedShutdown` and `server.terminationGracePeriodSeconds`.
- `null` in `server.parameters` leaves the parameter out, so a later values file can unset a parameter set by an earlier one. Before, the schema rejected it.
- `server.pdb.maxUnavailable: 0` and `server.pdb.minAvailable: 0` are rendered. Before, `minAvailable: 0` was dropped, and `maxUnavailable: 0` alone failed rendering.
- `server.startupProbe` with only `httpGet` set renders. Before, rendering failed on invalid YAML.
- `httpGet: null` in `server.startupProbe`, `server.readinessProbe` or `server.livenessProbe` uses a `tcpSocket` handler, like leaving `httpGet` out. Before, it enabled `httpGet`, so a later values file could not turn it off.
- A named `targetPort` in `server.service.extraServices` is quoted, so names like `on` are not read as booleans. A headless Service fails rendering with a named `targetPort`, which it uses as the port, instead of producing a Service the API server rejects.
- `null` in the object form of the `extraEnvs` keys and `server.otel.env` leaves the variable out, so a later values file can unset a variable set by an earlier one. Before, the schema rejected it.
- The varnish container gets no `env` key when it has no environment variable (`server.http.podIP: false`, no `server.extraEnvs`, and in Enterprise no agent or cluster). Before, a bare `env:` was rendered; Kubernetes read it as no variables, so the Pod is the same.
