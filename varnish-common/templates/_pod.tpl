{{/*
Sets up Pod annotations
*/}}
{{- define "varnish-common.podAnnotations" }}
{{- $section := default "server" .section }}
{{- $defaultVcl := osBase .Values.server.vclConfigPath }}
{{- $mseConfig := include "varnish-common.mseConfig" . }}
{{- $mse4Config := include "varnish-common.mse4Config" . }}
{{- $tlsConfig := include "varnish-common.tlsConfig" . }}
{{- $vclConfig := include "varnish-common.vclConfig" . }}
{{- $vclConfigs := omit .Values.server.vclConfigs $defaultVcl }}
{{- $cmdfileConfig := include "varnish-common.cmdfileConfig" . }}
{{- $extraManifests := .Values.extraManifests }}
{{- $checksum := dict }}
{{- if not (eq $mseConfig "") }}
{{- $checksum = (merge (dict (print "checksum/" $.Release.Name "-mse") (sha256sum $mseConfig)) $checksum) }}
{{- end }}
{{- if not (eq $mse4Config "") }}
{{- $checksum = (merge (dict (print "checksum/" $.Release.Name "-mse4") (sha256sum $mse4Config)) $checksum) }}
{{- end }}
{{- if not (eq $tlsConfig "") }}
{{- $checksum = (merge (dict (print "checksum/" $.Release.Name "-tls") (sha256sum $tlsConfig)) $checksum) }}
{{- end }}
{{- if not (eq $vclConfig "") }}
{{- $checksum = (merge (dict (print "checksum/" $.Release.Name "-vcl") (sha256sum $vclConfig)) $checksum) }}
{{- end }}
{{- if not (empty $vclConfigs) }}
{{- range $k, $v := $vclConfigs }}
{{- $checksum = (merge (dict (print "checksum/" $.Release.Name "-vcl-" (regexReplaceAll "\\W+" $k "-")) (sha256sum (tpl $v $))) $checksum) }}
{{- end }}
{{- end }}
{{- if not (eq $cmdfileConfig "") }}
{{- $checksum = (merge (dict (print "checksum/" $.Release.Name "-cmdfile") (sha256sum $cmdfileConfig)) $checksum) }}
{{- end }}
{{- if not (empty .Values.server.vcls.routes) }}
{{- $bundleData := dict
    "routes" .Values.server.vcls.routes
    "includes" .Values.server.vcls.includes
}}
{{- if include "varnish-common.isEnterprise" . }}
{{- $_ := set $bundleData "clusterEnabled" .Values.cluster.enabled }}
{{- end }}
{{- $checksum = (merge (dict (print "checksum/" $.Release.Name "-vcl-bundle") (sha256sum (toJson $bundleData))) $checksum) }}
{{- end }}
{{- if not (empty $extraManifests) }}
{{- range $v := $extraManifests }}
{{- if default false $v.checksum }}
{{- $tp := kindOf $v.data }}
{{- if eq $tp "string" }}
{{- $checksum = (merge (dict (print "checksum/" $.Release.Name "-extra-" $v.name) (sha256sum (tpl $v.data $))) $checksum) }}
{{- else }}
{{- $checksum = (merge (dict (print "checksum/" $.Release.Name "-extra-" $v.name) (sha256sum (toJson $v.data))) $checksum) }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}
{{- /*
varnishd reads the license at startup only, and the file is mounted with
subPath, which is never refreshed: the checksum of the license restarts the
Pods on the first upgrade after the Secret changed. lookup returns nothing
without a cluster (helm template, client-side dry runs), or when the Secret
does not exist yet: no annotation then.
*/}}
{{- if and (include "varnish-common.isEnterprise" .) .Values.server.licenseSecret }}
{{- $license := lookup "v1" "Secret" .Release.Namespace .Values.server.licenseSecret }}
{{- $licenseData := "" }}
{{- if $license }}
{{- $licenseData = index ($license.data | default dict) "varnish-enterprise.lic" | default "" }}
{{- end }}
{{- if $licenseData }}
{{- $checksum = (merge (dict (print "checksum/" $.Release.Name "-license") (sha256sum $licenseData)) $checksum) }}
{{- end }}
{{- end }}
{{- /*
The containers read the agent credentials with secretKeyRef, which a running
Pod never reads again: the checksum restarts the Pods when a value changed.
The key is short on purpose: its name part is limited to 63 characters, and a
release name can have 53. The checksum is not salted, so it lets a reader of
the Pod verify a guess of the values: values.yaml says so, and recommends the
"From" forms, which have no checksum.
*/}}
{{- $credentials := include "varnish-common.agentCredentials" . | fromJson }}
{{- if $credentials }}
{{- $checksum = (merge (dict (print "checksum/" $.Release.Name "-agent") (sha256sum (toJson $credentials))) $checksum) }}
{{- end }}
{{- include "varnish-common.toYamlField"
  (merge
    (dict
      "section" $section
      "fieldName" "annotations"
      "fieldKey" "podAnnotations"
      "extraFieldValues" $checksum)
    .) }}
{{- end }}

{{/*
Sets up Pod affinity depending on whether a YAML map or a string is given.
*/}}
{{- define "varnish-common.affinity" -}}
{{- if .Values.server.affinity }}
affinity:
  {{- $tp := kindOf .Values.server.affinity }}
  {{- if eq $tp "string" }}
    {{- tpl .Values.server.affinity . | trim | nindent 2 }}
  {{- else }}
    {{- toYaml .Values.server.affinity | nindent 2 }}
  {{- end }}
{{- end }}
{{- end }}

{{/*
Sets up Pod tolerations depending on whether a YAML map or a string is given.
*/}}
{{- define "varnish-common.tolerations" -}}
{{- if .Values.server.tolerations }}
tolerations:
  {{- $tp := kindOf .Values.server.tolerations }}
  {{- if eq $tp "string" }}
    {{- tpl .Values.server.tolerations . | trim | nindent 2 }}
  {{- else }}
    {{- toYaml .Values.server.tolerations | nindent 2 }}
  {{- end }}
{{- end }}
{{- end }}

{{/*
Sets up Pod topology spread constraints depending on whether a YAML list or a
string is given. A constraint without a labelSelector counts no pods and so
spreads nothing, so a missing or null one defaults to the pods of this release.
*/}}
{{- define "varnish-common.topologySpreadConstraints" -}}
{{- $constraints := .Values.server.topologySpreadConstraints | default list }}
{{- if kindIs "string" $constraints }}
{{- $constraints = tpl $constraints . | fromYamlArray }}
{{- end }}
{{- if not (kindIs "slice" $constraints) }}
{{- fail (printf "'server.topologySpreadConstraints' must be a list, got: %v" $constraints) }}
{{- end }}
{{- $out := list }}
{{- range $constraints }}
{{- /* fromYamlArray reports a parse error as a string entry, so this also
surfaces YAML errors from the template string form. */}}
{{- if not (kindIs "map" .) }}
{{- fail (printf "'server.topologySpreadConstraints' entries must be objects, got: %v" .) }}
{{- end }}
{{- $constraint := deepCopy . }}
{{- if kindIs "invalid" (index $constraint "labelSelector") }}
{{- $_ := set $constraint "labelSelector" (dict "matchLabels" (include "varnish-common.selectorLabels" $ | fromYaml)) }}
{{- end }}
{{- $out = append $out $constraint }}
{{- end }}
{{- if $out }}
topologySpreadConstraints:
  {{- toYaml $out | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Effective termination grace period of the Pod, as a bare number. An explicit
server.terminationGracePeriodSeconds wins. Otherwise it is the configured
shutdown delay (delayedHaltSeconds or delayedShutdown.sleep in preStop, plus
delayedShutdown.shutdownDelay in-engine) and a 60 second margin. The mempool
method has no upper bound to derive from, so it requires an explicit value.
Empty when the chart sets none: Kubernetes then applies its default (30).
*/}}
{{- define "varnish-common.terminationGracePeriodSecondsValue" -}}
{{- $method := .Values.server.delayedShutdown.method }}
{{- $delay := 0 }}
{{- if not (empty .Values.server.delayedHaltSeconds) }}
  {{- $delay = int .Values.server.delayedHaltSeconds }}
{{- else if eq $method "sleep" }}
  {{- $delay = int .Values.server.delayedShutdown.sleep.seconds }}
{{- end }}
{{- if eq $method "shutdown_delay" }}
  {{- $delay = add $delay (int .Values.server.delayedShutdown.shutdownDelay.seconds) }}
{{- end }}
{{- if not (empty .Values.server.terminationGracePeriodSeconds) }}
  {{- .Values.server.terminationGracePeriodSeconds }}
{{- else if and (eq $method "mempool") (empty .Values.server.delayedHaltSeconds) }}
  {{- fail "'server.terminationGracePeriodSeconds' must be set when 'server.delayedShutdown.method' is 'mempool'" }}
{{- else if gt (int $delay) 0 }}
  {{- add $delay 60 }}
{{- end }}
{{- end }}

{{/*
Sets up terminationGracePeriodSeconds, when the chart has a value for it.
*/}}
{{- define "varnish-common.terminationGracePeriodSeconds" -}}
{{- $seconds := include "varnish-common.terminationGracePeriodSecondsValue" . }}
{{- if $seconds }}
terminationGracePeriodSeconds: {{ $seconds }}
{{- end }}
{{- end }}

{{/*
Declares the Pod's imagePullSecrets
*/}}
{{- define "varnish-common.podImagePullSecrets" }}
{{- with .Values.global.imagePullSecrets }}
imagePullSecrets:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Declares the Pod's volume mounts.
*/}}
{{- define "varnish-common.podVolumes" }}
{{- $defaultVcl := osBase .Values.server.vclConfigPath }}
{{- $wrappedDefaultVCL := "wrapped-default.vcl" }}
volumes:
- name: {{ .Release.Name }}-varnish-vsm
  emptyDir:
    medium: "Memory"
- name: {{ .Release.Name }}-config-shared
  emptyDir:
    medium: "Memory"
{{- if and (include "varnish-common.isEnterprise" .) .Values.server.licenseSecret }}
- name: varnish-license-volume
  secret:
    secretName: {{ .Values.server.licenseSecret }}
{{- end}}
{{- if not (eq (include "varnish-common.mseConfig" .) "") }}
- name: {{ .Release.Name }}-config-mse
  configMap:
    name: {{ include "varnish-common.fullname" . }}-mse
{{- end }}
{{- if not (eq (include "varnish-common.mse4Config" .) "") }}
- name: {{ .Release.Name }}-config-mse4
  configMap:
    name: {{ include "varnish-common.fullname" . }}-mse4
{{- end }}
{{- if not (eq (include "varnish-common.tlsConfig" .) "") }}
- name: {{ .Release.Name }}-config-tls
  configMap:
    name: {{ include "varnish-common.fullname" . }}-tls
{{- end }}
{{- if not (empty .Values.server.vcls.routes) }}
- name: {{ .Release.Name }}-config-vcl-bundle-router
  configMap:
    name: {{ include "varnish-common.fullname" . }}-vcl-bundle-router
- name: {{ .Release.Name }}-config-vcl-bundle-cmds
  configMap:
    name: {{ include "varnish-common.fullname" . }}-vcl-bundle-cmds
{{- range .Values.server.vcls.routes }}
{{- $name := include "varnish-common.vclBundleNormalizeName" . }}
- name: {{ $.Release.Name }}-config-vcl-bundle-{{ include "varnish-common.vclBundleK8sName" $name }}
  configMap:
    name: {{ include "varnish-common.fullname" $ }}-vcl-bundle-{{ include "varnish-common.vclBundleK8sName" $name }}
{{- end }}
{{- range $filename, $_ := .Values.server.vcls.includes }}
- name: {{ $.Release.Name }}-config-vcl-bundle-include-{{ include "varnish-common.vclBundleK8sName" $filename }}
  configMap:
    name: {{ include "varnish-common.fullname" $ }}-vcl-bundle-include-{{ include "varnish-common.vclBundleK8sName" $filename }}
{{- end }}
{{- else }}
{{- if not (eq (include "varnish-common.vclConfig" .) "") }}
- name: {{ .Release.Name }}-config-vcl
  configMap:
    name: {{ include "varnish-common.fullname" . }}-vcl
{{- end }}
{{- $vclConfigs := omit .Values.server.vclConfigs $defaultVcl }}
{{- if not (empty $vclConfigs) }}
{{- range $k, $v := $vclConfigs }}
- name: {{ $.Release.Name }}-config-vcl-{{ regexReplaceAll "\\W+" $k "-" }}
  configMap:
    name: {{ include "varnish-common.fullname" $ }}-vcl-{{ regexReplaceAll "\\W+" $k "-" }}
{{- end }}
{{- end }}
{{- if (include "varnish-common.clusterEnabled" .) }}
- name: {{ $.Release.Name }}-config-vcl-{{ regexReplaceAll "\\W+" $wrappedDefaultVCL "-" }}
  configMap:
    name: {{ include "varnish-common.fullname" $ }}-vcl-{{ regexReplaceAll "\\W+" $wrappedDefaultVCL "-" }}
{{- end }}
{{- if not (eq (include "varnish-common.cmdfileConfig" .) "") }}
- name: {{ .Release.Name }}-config-cmdfile
  configMap:
    name: {{ include "varnish-common.fullname" . }}-cmdfile
{{- end }}
{{- end }}
{{- if and (include "varnish-common.agentEnabled" .) (not .Values.server.agent.persistence.enabled) (eq .Values.server.agent.persistence.enableWithVolumeName "") }}
- name: {{ .Release.Name }}-varnish-controller
  emptyDir: {}
{{- end }}
{{- if .Values.server.extraVolumes }}
  {{- $tp := kindOf .Values.server.extraVolumes }}
  {{- if eq $tp "string" }}
    {{- tpl .Values.server.extraVolumes . | trim | nindent 0 }}
  {{- else }}
    {{- toYaml .Values.server.extraVolumes | nindent 0 }}
  {{- end }}
{{- end }}
{{- end }}

{{/*
Declares a probe of the Varnish container. One handler per probe: more than one
fails. exec and grpc are rendered as given. tcpSocket and httpGet target
server.http.port, or server.tls.port when HTTP is disabled, whatever port they
set. On the TLS port, httpGet defaults to scheme HTTPS. Without a handler, the
probe is a tcpSocket on that port, except server.livenessProbe, which runs
varnishadm ping against the varnishd working directory. It stays a tcpSocket
when server.command is set or server.extraArgs holds a -n, as the chart then
does not know which -n varnishd runs with, and when the probe has a tcpSocket
key, even null: "tcpSocket:" with no value asked for the TCP check before the
default changed. Kubernetes does not expand $(VAR) in a probe command, so a
shell reads VARNISH_WORKDIR. A null exec, grpc or tcpSocket is unset, and a
probe holding nothing else is not rendered. An httpGet key counts as soon as
it is present: "httpGet:" with no value is how 1.x values ask for an HTTP check
on "/", so null cannot unset it.
*/}}
{{- define "varnish-common.varnishPodProbe" }}
{{- $section := default "server" .section }}
{{- $probeName := .probeName }}
{{- $probe := (get (get .Values $section) $probeName) }}
{{- $handlerNames := list "exec" "grpc" "tcpSocket" "httpGet" }}
{{- $handlers := list }}
{{- range $handlerNames }}
  {{- if and $probe (hasKey $probe .) (or (eq . "httpGet") (not (kindIs "invalid" (get $probe .)))) }}
    {{- $handlers = append $handlers . }}
  {{- end }}
{{- end }}
{{- $settings := dict }}
{{- if $probe }}
  {{- $settings = omit $probe "exec" "grpc" "tcpSocket" "httpGet" }}
{{- end }}
{{- $defaultExec := and (not $handlers) (eq $section "server") (eq $probeName "livenessProbe") (not .Values.server.command) }}
{{- if and $defaultExec $probe (hasKey $probe "tcpSocket") }}
  {{- $defaultExec = false }}
{{- end }}
{{- if $defaultExec }}
  {{- $extraArgs := .Values.server.extraArgs }}
  {{- if kindIs "string" $extraArgs }}
    {{- $extraArgs = regexSplit "\\s+" (trim $extraArgs) -1 }}
  {{- end }}
  {{- if kindIs "slice" $extraArgs }}
    {{- range $extraArgs }}
      {{- if hasPrefix "-n" (toString .) }}
        {{- $defaultExec = false }}
      {{- end }}
    {{- end }}
    {{- /* "-T none": varnishd has no CLI listener for varnishadm to connect to */}}
    {{- if regexMatch "(^| )-T ?none( |$)" (join " " $extraArgs) }}
      {{- $defaultExec = false }}
    {{- end }}
  {{- end }}
{{- end }}
{{- if or $handlers $settings }}
{{- if gt (len $handlers) 1 }}
  {{- fail (printf "'%s.%s' sets more than one handler (%s): keep one and remove the others" $section $probeName (join ", " $handlers)) }}
{{- end }}
{{- $handler := "tcpSocket" }}
{{- if $handlers }}
  {{- $handler = first $handlers }}
{{- end }}
{{- $probeName }}:
{{- if $defaultExec }}
  exec:
    command:
    {{- if eq (include "varnish-common.workDir" .) "" }}
      - varnishadm
      - ping
    {{- else }}
      - /bin/sh
      - -c
      - exec varnishadm -n "$VARNISH_WORKDIR" ping
    {{- end }}
{{- else if has $handler (list "exec" "grpc") }}
  {{- toYaml (pick $probe $handler) | nindent 2 }}
{{- else }}
  {{- $port := include "varnish-common.probePort" . }}
  {{- if not $port }}
  {{- fail (printf "'%s.%s' needs a listener to probe: enable 'server.http.enabled' or 'server.tls.enabled', give the probe an exec or grpc handler, or disable it" $section $probeName) }}
  {{- end }}
  {{- if eq $handler "tcpSocket" }}
  tcpSocket:
    port: {{ $port }}
  {{- else }}
  {{- $httpGet := dict }}
  {{- if kindIs "map" $probe.httpGet }}
    {{- $httpGet = omit $probe.httpGet "port" }}
  {{- end }}
  {{- if not (hasKey $httpGet "path") }}
    {{- $httpGet = set $httpGet "path" "/" }}
  {{- end }}
  {{- /* an empty or null scheme is HTTP for Kubernetes, like no scheme */}}
  {{- if not (or .Values.server.http.enabled (get $httpGet "scheme")) }}
    {{- $httpGet = set $httpGet "scheme" "HTTPS" }}
  {{- end }}
  httpGet:
    port: {{ $port }}
    {{- toYaml $httpGet | nindent 4 }}
  {{- end }}
{{- end }}
{{- with $settings }}
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Declares the Varnish container
*/}}
{{- define "varnish-common.serverContainer" -}}
{{- $mseConfig := include "varnish-common.mseConfig" . }}
{{- $mse4Config := include "varnish-common.mse4Config" . }}
{{- $tlsConfig := include "varnish-common.tlsConfig" . }}
{{- $cmdfileConfig := include "varnish-common.cmdfileConfig" . }}
{{- $defaultVcl := osBase .Values.server.vclConfigPath -}}
{{/*
Composing the $varnishArgs list or arguments
*/}}
{{- $varnishArgs := list "/usr/sbin/varnishd" "-F" }}
{{- if include "varnish-common.isSet" .Values.server.admin.port }}
  {{- $varnishArgs = concat $varnishArgs (list "-T" ( printf "%s:%v" .Values.server.admin.address .Values.server.admin.port )) }}
{{- end }}
{{- $wrappedDefaultVCL := "wrapped-default.vcl" }}
{{- if not (empty .Values.server.vcls.routes) }}
  {{- $varnishArgs = concat $varnishArgs (list "-I" "/etc/varnish/vcls/cmds.cli" "-f" "") }}
{{- else }}
  {{- if (include "varnish-common.agentEnabled" .) }}
    {{- if not (eq $cmdfileConfig "") }}
      {{ fail "Cannot enable both cmdfile and agent, use either: 'server.cmdfileConfig' or 'server.agent.enabled'" }}
    {{- else if .Values.server.initAgent.enabled }}
      {{- $varnishArgs = concat $varnishArgs (list "-I" "/etc/varnish/shared/agent/cmds.cli") }}
    {{- else }}
      {{- $varnishArgs = concat $varnishArgs (list "-I" "/var/lib/varnish-controller/varnish-controller-agent/$(VARNISH_CONTROLLER_AGENT_NAME)/cmds.cli") }}
    {{- end }}
  {{- else if not (eq $cmdfileConfig "") }}
    {{- $varnishArgs = concat $varnishArgs (list "-I" .Values.server.cmdfileConfigPath) }}
  {{- end }}
  {{- if (include "varnish-common.clusterEnabled" .) }}
    {{- $varnishArgs = concat $varnishArgs (list "-f" ( list (dir .Values.server.vclConfigPath) $wrappedDefaultVCL | join "/" )) }}
  {{- else }}
    {{- $varnishArgs = concat $varnishArgs (list "-f" ( .Values.server.vclConfigPath )) }}
  {{- end }}
{{- end -}}
{{/*
    Parameter list
*/}}
{{- $threadParams := dict }}
{{- range $pKey, $pValue := dict
    "thread_pool_min" .Values.server.minThreads
    "thread_pool_max" .Values.server.maxThreads
    "thread_pool_timeout" .Values.server.threadTimeout }}
  {{- if include "varnish-common.isSet" $pValue }}
    {{- $_ := set $threadParams $pKey (toString $pValue) }}
  {{- end }}
{{- end }}
{{- $varnishParams := merge $threadParams .Values.server.parameters }}
{{- if eq .Values.server.delayedShutdown.method "shutdown_delay" }}
  {{- if not (include "varnish-common.isEnterprise" .) }}
    {{- fail "'server.delayedShutdown.method' 'shutdown_delay' requires Varnish Enterprise, use 'sleep' or 'mempool' instead" }}
  {{- end }}
  {{- $varnishParams = merge (dict
    "shutdown_delay" .Values.server.delayedShutdown.shutdownDelay.seconds
    "shutdown_close" "off") $varnishParams }}
{{- end -}}
{{- range $pKey, $pValue := $varnishParams }}
  {{- $pTp := kindOf $pValue }}
  {{- if eq $pTp "slice" }}
    {{- $varnishArgs = concat $varnishArgs (list "-p" (print (snakecase $pKey) "=" (join "," $pValue))) }}
  {{- else }}
    {{- $varnishArgs = concat $varnishArgs (list "-p" (print (snakecase $pKey) "=" (toString $pValue))) }}
  {{- end }}
{{- end -}}
{{/*
    Working directory
*/}}
{{- if eq (include "varnish-common.workDir" .) "-" }}
{{- $varnishArgs = concat $varnishArgs (list "-n" "$(VARNISH_WORKDIR)" )  }}
{{- else if not (eq (include "varnish-common.workDir" .) "") }}
{{- $varnishArgs = concat $varnishArgs (list "-n" (include "varnish-common.workDir" .)) }}
{{- end }}
{{/*
    TTL
*/}}
{{- if include "varnish-common.isSet" .Values.server.ttl }}
{{- $varnishArgs = concat $varnishArgs (list "-t" (toString .Values.server.ttl)) }}
{{- end }}
{{/*
    Listen address
*/}}
{{- if .Values.server.http.enabled }}
    {{- if .Values.server.http.podIP }}
      {{- $varnishArgs = concat $varnishArgs (list "-a" ( print "http=$(POD_IP)" ":" (toString .Values.server.http.port) )) }}
    {{- else }}
      {{- $varnishArgs = concat $varnishArgs (list "-a" ( printf "http=%s:%s" (toString .Values.server.http.address) (toString .Values.server.http.port) )) }}
    {{- end }}
{{- end -}}
{{/*
    Secret, written by the secret init container
*/}}
{{- $varnishArgs = concat $varnishArgs (list "-S" "/etc/varnish/shared/secret" ) }}
{{/*
    MSE
*/}}
{{- if include "varnish-common.isEnterprise" . }}
{{- if and (and (eq (kindOf .Values.server.mse.enabled) "bool") .Values.server.mse.enabled) .Values.server.mse4.enabled }}
  {{- fail "Only one of MSE or MSE4 can be enabled at the same time: 'server.mse.enabled' or 'server.mse4.enabled'" }}
{{- else if include "varnish-common.mseEnabled" . }}
  {{- if and .Values.server.mse.memoryTarget (not (eq .Values.server.mse.memoryTarget "")) }}
    {{- $varnishArgs = concat $varnishArgs (list "-p" (print "memory_target=" (toString .Values.server.mse.memoryTarget)))}}
  {{- end }}
  {{- if (not (empty $mseConfig)) }}
    {{- $varnishArgs = concat $varnishArgs (list "-s" (print "mse,/etc/varnish/mse.conf")) }}
  {{- else }}
    {{- $varnishArgs = concat $varnishArgs (list "-s" "mse") }}
  {{- end }}
{{- else if .Values.server.mse4.enabled }}
  {{- if and .Values.server.mse4.memoryTarget (not (eq .Values.server.mse4.memoryTarget "")) }}
    {{- $varnishArgs = concat $varnishArgs (list "-p" (print "memory_target=" (toString .Values.server.mse4.memoryTarget))) }}
  {{- end }}
  {{- if (not (empty $mse4Config)) }}
    {{- $varnishArgs = concat $varnishArgs (list "-s" (print "mse4,/etc/varnish/mse4.conf")) }}
  {{- else }}
    {{- $varnishArgs = concat $varnishArgs (list "-s" "mse4") }}
  {{- end }}
{{- else }}
{{- fail "Either MSE or MSE4 must be enabled: 'server.mse.enabled' or 'server.mse4.enabled'" }}
{{- end -}}
{{- end -}}
{{/*
    TLS
*/}}
{{- if .Values.server.tls.enabled }}
  {{- if not (eq $tlsConfig "") }}
    {{- $varnishArgs = concat $varnishArgs (list "-A" "/etc/varnish/tls.conf") }}
  {{- else }}
    {{- $varnishArgs = concat $varnishArgs (list "-a" ( printf "https=%s:%s,https" (toString .Values.server.tls.address) (toString .Values.server.tls.port) )) }}
  {{- end }}
{{- end -}}
{{/*
    Extra arguments
*/}}
{{- if eq (kindOf .Values.server.extraArgs) "string" }}
  {{- $extra := .Values.server.extraArgs | default "" | trim -}}
  {{- if $extra }}
    {{- $varnishArgs = concat $varnishArgs ( regexSplit "\\s+" $extra -1 ) -}}
  {{- end }}
{{- else if eq (kindOf .Values.server.extraArgs) "slice" }}
  {{- range .Values.server.extraArgs }}
    {{- $varnishArgs = append $varnishArgs (toString .) -}}
  {{- end }}
{{- else if .Values.server.extraArgs }}
  {{- fail (printf "Validation failed: .Values.server.extraArgs should be a string or list, not a %s" (kindOf .Values.server.extraArgs)) }}
{{- end }}
{{/*
    Extra Listeners
*/}}
{{- range .Values.server.extraListens }}
  {{- $extraArg := "" }}
  {{- if .name }}
    {{- $extraArg = print $extraArg .name "=" }}
  {{- end }}
  {{- if and .address .port }}
    {{- $extraArg = print $extraArg .address ":" .port }}
  {{- else if .port }}
    {{- $extraArg = print $extraArg ":" .port }}
  {{- else if .path }}
    {{- $extraArg = print $extraArg .path }}
    {{- if .user }}
      {{- $extraArg = print $extraArg ",user=" .user }}
    {{- end }}
    {{- if .group }}
      {{- $extraArg = print $extraArg ",group=" .group }}
    {{- end }}
    {{- if .mode }}
      {{- $extraArg = print $extraArg ",mode=" .mode }}
    {{- end }}
  {{- else }}
    {{ fail "Extra listens require either port or path: 'server.extraListens[].port' or 'server.extraListens[].path'" }}
  {{- end }}
  {{- if .proto }}
    {{- $extraArg = print $extraArg "," .proto }}
  {{- end }}
  {{- $varnishArgs = concat $varnishArgs (list "-a" $extraArg) }}
{{- end -}}
- name: {{ .Chart.Name }}
  {{- include "varnish-common.securityContext" (merge (dict "section" "server") .) | nindent 2 }}
  {{- include "varnish-common.image" (merge (dict "image" .Values.server.image) .) | nindent 2 }}
  ports:
    {{- if .Values.server.http.enabled }}
    - name: http
      containerPort: {{ .Values.server.http.port }}
      protocol: TCP
      {{- if and .Values.server.http.hostPort (not (empty .Values.server.http.hostPort)) }}
      hostPort: {{ .Values.server.http.hostPort }}
      {{- end }}
    {{- end }}
    {{- if .Values.server.tls.enabled }}
    - name: https
      containerPort: {{ .Values.server.tls.port }}
      protocol: TCP
      {{- if and .Values.server.tls.hostPort (not (empty .Values.server.tls.hostPort)) }}
      hostPort: {{ .Values.server.tls.hostPort }}
      {{- end }}
    {{- end }}
    {{- range .Values.server.extraListens }}
    {{- if not .name }}
    {{- fail "Name must be set in extraListens: 'server.extraListens[].name'" }}
    {{- end }}
    {{- if .port }}
    - name: extra-{{ .name }}
      containerPort: {{ .port }}
      protocol: TCP
      {{- if and .hostPort (not (empty .hostPort)) }}
      hostPort: {{ .hostPort }}
      {{- end }}
    {{- end }}
    {{- end }}
  {{- include "varnish-common.varnishPodProbe" (merge (dict "probeName" "startupProbe") .) | nindent 2 }}
  {{- include "varnish-common.varnishPodProbe" (merge (dict "probeName" "livenessProbe") .) | nindent 2 }}
  {{- include "varnish-common.varnishPodProbe" (merge (dict "probeName" "readinessProbe") .) | nindent 2 }}
  {{- include "varnish-common.resources" (merge (dict "section" "server") .) | nindent 2 }}
  env:
    {{- if and .Values.server.http.enabled .Values.server.http.podIP }}
    - name: POD_IP
      valueFrom:
        fieldRef:
          fieldPath: status.podIP
    {{- end }}
    {{- if include "varnish-common.isEnterprise" . }}
    {{- if and (and (eq (kindOf .Values.server.mse.enabled) "bool") .Values.server.mse.enabled) .Values.server.mse4.enabled }}
    {{- fail "Only one of MSE or MSE4 can be enabled at the same time: 'server.mse.enabled' or 'server.mse4.enabled'" }}
    {{- else if include "varnish-common.mseEnabled" . }}
    {{- if and .Values.server.mse.memoryTarget (not (eq .Values.server.mse.memoryTarget "")) }}
    - name: MSE_MEMORY_TARGET
      value: {{ .Values.server.mse.memoryTarget | quote }}
    {{- end }}
    {{- if (not (empty $mseConfig)) }}
    - name: MSE_CONFIG
      value: /etc/varnish/mse.conf
    {{- end }}
    {{- else if .Values.server.mse4.enabled }}
    {{- if and .Values.server.mse4.memoryTarget (not (eq .Values.server.mse4.memoryTarget "")) }}
    - name: MSE_MEMORY_TARGET
      value: {{ .Values.server.mse4.memoryTarget | quote }}
    {{- end }}
    {{- if (not (empty $mse4Config)) }}
    - name: MSE4_CONFIG
      value: /etc/varnish/mse4.conf
    {{- else }}
    - name: VARNISH_STORAGE_BACKEND
      value: "mse4"
    {{- end }}
    {{- else }}
    {{- fail "Either MSE or MSE4 must be enabled: 'server.mse.enabled' or 'server.mse4.enabled'" }}
    {{- end }}
    {{- end }}

    {{- if .Values.server.tls.enabled }}
    {{- if not (eq $tlsConfig "") }}
    - name: VARNISH_TLS_CFG
      value: /etc/varnish/tls.conf
    {{- else }}
    - name: VARNISH_TLS_CFG
      value: "true"
    {{- end }}
    {{- end }}
    {{- if and (include "varnish-common.agentEnabled" .) (not .Values.server.initAgent.enabled) }}
    {{- include "varnish-common.agentNameEnv" . | nindent 4 }}
    {{- end }}
    {{- include "varnish-common.workDirEnv" (dict "name" "VARNISH_WORKDIR" "Values" .Values) | nindent 4 }}
    {{- if (include "varnish-common.clusterEnabled" .) }}
    {{- include "varnish-common.clusterEnv" . | nindent 4 }}
    {{- end }}
    {{- include "varnish-common.toEnv" (merge (dict "envs" .Values.server.extraEnvs) .) | nindent 4 }}
  {{- if .Values.server.command }}
  command:
    {{- .Values.server.command | toYaml | nindent 4 }}
  {{- else }}
  command:
    {{- $varnishArgs | toYaml | nindent 4 }}
  {{- end }}
  volumeMounts:
    - name: {{ .Release.Name }}-varnish-vsm
      mountPath: /var/lib/varnish
    - name: {{ .Release.Name }}-config-shared
      mountPath: /etc/varnish/shared
    {{- if and (include "varnish-common.isEnterprise" .) .Values.server.licenseSecret }}
    - name: varnish-license-volume
      mountPath: /etc/varnish/varnish-enterprise.lic
      readOnly: true
      subPath: varnish-enterprise.lic
    {{- end}}
    {{- if not (eq (include "varnish-common.mseConfig" .) "") }}
    - name: {{ .Release.Name }}-config-mse
      mountPath: /etc/varnish/mse.conf
      subPath: mse.conf
    {{- end }}
    {{- if not (eq (include "varnish-common.mse4Config" .) "") }}
    - name: {{ .Release.Name }}-config-mse4
      mountPath: /etc/varnish/mse4.conf
      subPath: mse4.conf
    {{- end }}
    {{- if not (eq $tlsConfig "") }}
    - name: {{ .Release.Name }}-config-tls
      mountPath: /etc/varnish/tls.conf
      subPath: tls.conf
    {{- end }}
    {{- if not (empty .Values.server.vcls.routes) }}
    - name: {{ .Release.Name }}-config-vcl-bundle-router
      mountPath: /etc/varnish/vcls/router.vcl
      subPath: router.vcl
    - name: {{ .Release.Name }}-config-vcl-bundle-cmds
      mountPath: /etc/varnish/vcls/cmds.cli
      subPath: cmds.cli
    {{- range .Values.server.vcls.routes }}
    {{- $name := include "varnish-common.vclBundleNormalizeName" . }}
    - name: {{ $.Release.Name }}-config-vcl-bundle-{{ include "varnish-common.vclBundleK8sName" $name }}
      mountPath: /etc/varnish/vcls/{{ $name }}.vcl
      subPath: {{ $name }}.vcl
    {{- end }}
    {{- range $filename, $_ := .Values.server.vcls.includes }}
    - name: {{ $.Release.Name }}-config-vcl-bundle-include-{{ include "varnish-common.vclBundleK8sName" $filename }}
      mountPath: /etc/varnish/vcls/{{ clean $filename }}
      subPath: {{ base $filename }}
    {{- end }}
    {{- else }}
    {{- if not (eq (include "varnish-common.vclConfig" .) "") }}
    - name: {{ .Release.Name }}-config-vcl
      mountPath: {{ .Values.server.vclConfigPath | quote }}
      subPath: {{ $defaultVcl }}
    {{- end }}
    {{- $vclConfigs := omit .Values.server.vclConfigs $defaultVcl }}
    {{- if not (empty $vclConfigs) }}
    {{- range $k, $v := $vclConfigs }}
    - name: {{ $.Release.Name }}-config-vcl-{{ regexReplaceAll "\\W+" $k "-" }}
      mountPath: {{ list (dir $.Values.server.vclConfigPath) $k | join "/" | quote }}
      subPath: {{ $k | quote }}
    {{- end }}
    {{- end }}
    {{- if (include "varnish-common.clusterEnabled" .) }}
    {{- $wrappedDefaultVCL := "wrapped-default.vcl" }}
    - name: {{ $.Release.Name }}-config-vcl-{{ regexReplaceAll "\\W+" $wrappedDefaultVCL "-" }}
      mountPath: {{ list (dir $.Values.server.vclConfigPath) $wrappedDefaultVCL | join "/" | quote }}
      subPath: {{ $wrappedDefaultVCL | quote }}
    {{- end }}
    {{- if not (eq (include "varnish-common.cmdfileConfig" .) "") }}
    - name: {{ .Release.Name }}-config-cmdfile
      mountPath: {{ .Values.server.cmdfileConfigPath | quote }}
      subPath: cmds.cli
    {{- end }}
    {{- end }}
    {{- if and (eq .Values.server.kind "StatefulSet") (and (include "varnish-common.mseEnabled" .) .Values.server.mse.persistence.enabled) }}
    - name: {{ .Release.Name }}-mse
      mountPath: {{ .Values.server.mse.persistence.mountPath }}
    {{- end }}
    {{- if and (eq .Values.server.kind "StatefulSet") (and (include "varnish-common.mse4Enabled" .) .Values.server.mse4.persistence.enabled) }}
    - name: {{ .Release.Name }}-mse4
      mountPath: {{ .Values.server.mse4.persistence.mountPath }}
    {{- end }}
    {{- if (include "varnish-common.agentEnabled" .) }}
    {{- if not (eq .Values.server.agent.persistence.enableWithVolumeName "") }}
    - name: {{ .Values.server.agent.persistence.enableWithVolumeName }}
      mountPath: /var/lib/varnish-controller
    {{- else }}
    - name: {{ .Release.Name }}-varnish-controller
      mountPath: /var/lib/varnish-controller
    {{- end }}
    {{- end }}
    {{- if .Values.server.extraVolumeMounts }}
      {{- $tp := kindOf .Values.server.extraVolumeMounts }}
      {{- if eq $tp "string" }}
        {{- tpl .Values.server.extraVolumeMounts . | trim | nindent 4 }}
      {{- else }}
        {{- toYaml .Values.server.extraVolumeMounts | nindent 4 }}
      {{- end }}
    {{- end }}
  {{- if or .Values.server.delayedHaltSeconds (eq .Values.server.delayedShutdown.method "sleep") }}
  {{ $haltSeconds := 0 }}
  {{- if .Values.server.delayedHaltSeconds }}
  {{ $haltSeconds = .Values.server.delayedHaltSeconds }}
  {{- else }}
  {{ $haltSeconds = .Values.server.delayedShutdown.sleep.seconds }}
  {{- end }}
  lifecycle:
    preStop:
      exec:
        command: ["/bin/sleep", {{ $haltSeconds | quote }}]
  {{- else if eq .Values.server.delayedShutdown.method "mempool" }}
  lifecycle:
    preStop:
      exec:
        command:
        - /bin/sh
        - -c
        - |
          set -e
          while [ "$(varnishstat {{ if not (eq (include "varnish-common.workDir" .) "") }}-n "$VARNISH_WORKDIR" {{ end }}-1 | awk '/MEMPOOL.sess[0-9]+.live/ { a+=$2 } END { print a }')" -ne 0 ]; do
            echo >&2 "Waiting for Varnish to drain connections..."
            sleep {{ .Values.server.delayedShutdown.mempool.pollSeconds }}
          done
          sleep {{ .Values.server.delayedShutdown.mempool.waitSeconds }}
  {{- end }}
{{- end }}

{{/*
Declares the Varnish NCSA container
*/}}
{{- define "varnish-common.ncsaContainer" -}}
{{- if .Values.server.varnishncsa.enabled }}
- name: {{ .Chart.Name }}-ncsa
  {{- include "varnish-common.securityContext" (merge (dict "section" "server.varnishncsa") .) | nindent 2 }}
  {{- include "varnish-common.image" (merge (dict "base" .Values.server.image "image" .Values.server.varnishncsa.image) .) | nindent 2 }}
  {{- include "varnish-common.resources" (merge (dict "section" "server.varnishncsa") .) | nindent 2 }}
  command: ["/usr/bin/varnishncsa"]
  {{- $ncsaArgs := list }}
  {{- if not (eq (include "varnish-common.workDir" .) "") }}
    {{- $ncsaArgs = list "-n" "$(VARNISH_WORKDIR)" }}
  {{- end }}
  {{- if eq (kindOf .Values.server.varnishncsa.extraArgs) "string" }}
    {{- $extra := .Values.server.varnishncsa.extraArgs | trim }}
    {{- if $extra }}
      {{- $ncsaArgs = concat $ncsaArgs (regexSplit "\\s+" $extra -1) }}
    {{- end }}
  {{- else if .Values.server.varnishncsa.extraArgs }}
    {{- range .Values.server.varnishncsa.extraArgs }}
      {{- $ncsaArgs = append $ncsaArgs (toString .) }}
    {{- end }}
  {{- end }}
  {{- if $ncsaArgs }}
  args: {{- toYaml $ncsaArgs | nindent 4 }}
  {{- end }}
  env:
    - name: VSM_NOPID
      value: "1"
    {{- include "varnish-common.workDirEnv" (dict "name" "VARNISH_WORKDIR" "Values" .Values) | nindent 4 }}
  {{- if .Values.server.varnishncsa.extraEnvs }}
    {{- include "varnish-common.toEnv" (merge (dict "envs" .Values.server.varnishncsa.extraEnvs) .) | trim | nindent 4 }}
  {{- end }}
  volumeMounts:
    - name: {{ .Release.Name }}-varnish-vsm
      mountPath: /var/lib/varnish
    - name: {{ .Release.Name }}-config-shared
      mountPath: /etc/varnish/shared
    {{- if .Values.server.varnishncsa.extraVolumeMounts }}
    {{- $tp := kindOf .Values.server.varnishncsa.extraVolumeMounts }}
    {{- if eq $tp "string" }}
    {{- tpl .Values.server.varnishncsa.extraVolumeMounts . | trim | nindent 4 }}
    {{- else }}
    {{- toYaml .Values.server.varnishncsa.extraVolumeMounts | nindent 4 }}
    {{- end }}
    {{- end }}
{{- end }}
{{- end }}


{{/*
Declares the Varnish Otel container
*/}}
{{- define "varnish-common.otelContainer" -}}
{{- if .Values.server.otel.enabled }}
- name: {{ .Chart.Name }}-otel
  {{- include "varnish-common.securityContext" (merge (dict "section" "server.otel") .) | nindent 2 }}
  {{- include "varnish-common.image" (merge (dict "base" .Values.server.image "image" .Values.server.otel.image) .) | nindent 2 }}
  {{- include "varnish-common.resources" (merge (dict "section" "server.otel") .) | nindent 2 }}
  command: ["/usr/bin/varnish-otel"]
  env:
    {{- include "varnish-common.workDirEnv" (dict "name" "OTEL_VARNISH_WORKDIR" "Values" .Values) | nindent 4 }}
  {{- if .Values.server.otel.env }}
    {{- include "varnish-common.toEnv" (merge (dict "envs" .Values.server.otel.env) .) | nindent 4 }}
  {{- end }}
  volumeMounts:
    - name: {{ .Release.Name }}-varnish-vsm
      mountPath: /var/lib/varnish
    - name: {{ .Release.Name }}-config-shared
      mountPath: /etc/varnish/shared
{{- end }}
{{- end }}

{{/*
Declares the Varnish Controller Agent container
*/}}
{{- define "varnish-common.agentContainer" -}}
{{- if (include "varnish-common.agentEnabled" .) }}
{{- if eq (include "varnish-common.workDir" .) "" }}
  {{- fail "'server.workDir' cannot be empty when 'server.agent.enabled' is set" }}
{{- end }}
- name: {{ .Chart.Name }}-agent
  {{- include "varnish-common.securityContext" (merge (dict "section" "server.agent") .) | nindent 2 }}
  {{- include "varnish-common.image" (merge (dict "image" .Values.server.agent.image) .) | nindent 2 }}
  env:
    - name: VARNISH_CONTROLLER_VARNISH_HOST
      valueFrom:
        fieldRef:
          fieldPath: status.podIP
    - name: VARNISH_CONTROLLER_VARNISH_ADMIN_HOST
      value: {{ .Values.server.admin.address | quote }}
    - name: VARNISH_CONTROLLER_VARNISH_ADMIN_PORT
      value: {{ .Values.server.admin.port | quote }}
    - name: VARNISH_CONTROLLER_VARNISH_NAME
      value: {{ (include "varnish-common.workDir" .) | quote }}
    {{- if .Values.server.http.enabled }}
    - name: VARNISH_CONTROLLER_VARNISH_PORT
      value: {{ .Values.server.http.port | quote }}
    {{- else }}
    {{- fail "HTTP support must be enabled to enable Varnish Controller Agent: 'server.http.enabled'" }}
    {{- end }}
    - name: VARNISH_CONTROLLER_VARNISH_SECRET
      value: /etc/varnish/shared/secret
    {{- include "varnish-common.agentNameEnv" . | nindent 4 }}
    {{- if and .Values.server.agent.logLevel (not (eq .Values.server.agent.logLevel "")) }}
    - name: VARNISH_CONTROLLER_LOG
      value: {{ .Values.server.agent.logLevel | quote }}
    {{- end }}
    {{- include "varnish-common.natsServer" . | indent 4 }}
    {{- if and .Values.server.agent.tags (not (empty .Values.server.agent.tags)) }}
    - name: VARNISH_CONTROLLER_TAGS
      value: {{ .Values.server.agent.tags | join "," | quote }}
    {{- end }}
    {{- if and .Values.server.agent.location .Values.server.agent.location.longitude (not (eq .Values.server.agent.location.longitude "")) }}
    - name: VARNISH_CONTROLLER_LONGITUDE
      value: {{ .Values.server.agent.location.longitude | quote }}
    {{- end }}
    {{- if and .Values.server.agent.location .Values.server.agent.location.latitude (not (eq .Values.server.agent.location.latitude "")) }}
    - name: VARNISH_CONTROLLER_LATITUDE
      value: {{ .Values.server.agent.location.latitude | quote }}
    {{- end }}
    {{- if not (empty .Values.server.baseUrl) }}
    - name: VARNISH_CONTROLLER_BASE_URL
      value: {{ .Values.server.baseUrl | quote }}
    {{- else }}
    {{- $httpPort := toString .Values.server.http.port }}
    - name: VARNISH_CONTROLLER_BASE_URL
      value: {{ printf "http://$(VARNISH_CONTROLLER_VARNISH_HOST)%s" (ternary "" (printf ":%s" $httpPort) (eq $httpPort "80")) | quote }}
    {{- end }}
    {{- $credentials := include "varnish-common.agentCredentials" . | fromJson }}
    {{- $tokenFrom := .Values.server.agent.privateTokenFrom | default dict }}
    {{- if hasKey $credentials "private-token" }}
    - name: VARNISH_CONTROLLER_PRIVATE_TOKEN
      valueFrom:
        secretKeyRef:
          name: {{ include "varnish-common.agentCredentialsName" . | quote }}
          key: private-token
    {{- else if $tokenFrom.name }}
    - name: VARNISH_CONTROLLER_PRIVATE_TOKEN
      valueFrom:
        secretKeyRef:
          name: {{ $tokenFrom.name | quote }}
          key: {{ $tokenFrom.key | quote }}
    {{- end }}
    {{- include "varnish-common.toEnv" (merge (dict "envs" .Values.server.agent.extraEnvs) .) | nindent 4 }}
  {{- include "varnish-common.resources" (merge (dict "section" "server.agent") .) | nindent 2 }}
  command: ["/usr/bin/varnish-controller-agent"]
  {{- if and .Values.server.agent.extraArgs (not (empty .Values.server.agent.extraArgs)) }}
  {{- $agentArgs := list }}
  {{- range .Values.server.agent.extraArgs }}
    {{- $agentArgs = append $agentArgs (toString .) }}
  {{- end }}
  args: {{- toYaml $agentArgs | nindent 4 }}
  {{- end }}
  volumeMounts:
    - name: {{ .Release.Name }}-varnish-vsm
      mountPath: /var/lib/varnish
    - name: {{ .Release.Name }}-config-shared
      mountPath: /etc/varnish/shared
    {{- if not (eq (include "varnish-common.vclConfig" .) "") }}
    - name: {{ .Release.Name }}-config-vcl
      mountPath: {{ .Values.server.vclConfigPath | quote }}
      subPath: {{ osBase .Values.server.vclConfigPath }}
    {{- end }}
    {{- $vclConfigs := omit .Values.server.vclConfigs (osBase .Values.server.vclConfigPath) }}
    {{- if not (empty $vclConfigs) }}
    {{- range $k, $v := $vclConfigs }}
    - name: {{ $.Release.Name }}-config-vcl-{{ regexReplaceAll "\\W+" $k "-" }}
      mountPath: {{ list (dir $.Values.server.vclConfigPath) $k | join "/" | quote }}
      subPath: {{ $k | quote }}
    {{- end }}
    {{- end }}
    {{- if not (eq (include "varnish-common.cmdfileConfig" .) "") }}
    - name: {{ .Release.Name }}-config-cmdfile
      mountPath: {{ .Values.server.cmdfileConfigPath | quote }}
      subPath: cmds.cli
    {{- end }}
    {{- if not (eq .Values.server.agent.persistence.enableWithVolumeName "") }}
    - name: {{ .Values.server.agent.persistence.enableWithVolumeName }}
      mountPath: /var/lib/varnish-controller
    {{- else }}
    - name: {{ .Release.Name }}-varnish-controller
      mountPath: /var/lib/varnish-controller
    {{- end }}
    {{- if .Values.server.agent.extraVolumeMounts }}
    {{- $tp := kindOf .Values.server.agent.extraVolumeMounts }}
    {{- if eq $tp "string" }}
    {{- tpl .Values.server.agent.extraVolumeMounts . | trim | nindent 4 }}
    {{- else }}
    {{- toYaml .Values.server.agent.extraVolumeMounts | nindent 4 }}
    {{- end }}
    {{- end }}
{{- end }}
{{- end }}

{{/*
Seconds the vcli preStop hook may wait: the Pod's termination grace period
minus 5 seconds, or 25 when the chart sets none (Kubernetes default of 30).
*/}}
{{- define "varnish-common.vcliPreStopDeadline" -}}
{{- $grace := include "varnish-common.terminationGracePeriodSecondsValue" . }}
{{- if $grace }}{{ max 1 (sub (int $grace) 5) }}{{ else }}25{{ end }}
{{- end }}

{{/*
Declares the Varnish Controller VCLI container for agent auto-removal
*/}}
{{- define "varnish-common.vcliContainer" -}}
{{- if and (include "varnish-common.agentEnabled" .) (eq .Values.server.agent.autoRemove.method "vcli") }}
- name: {{ .Chart.Name }}-vcli
  {{- include "varnish-common.securityContext" (merge (dict "section" "server.agent.autoRemove.vcli") .) | nindent 2 }}
  {{- include "varnish-common.image" (merge (dict "image" .Values.server.agent.autoRemove.vcli.image) .) | nindent 2 }}
  {{- /* No login here: the container must start without the Controller API.
         The trap lets the container stop on SIGTERM, which PID 1 otherwise ignores. */}}
  command:
    - /bin/sh
    - -c
    - |
      trap 'exit 0' TERM INT
      sleep inf &
      wait $!
  env:
    {{- if .Values.server.agent.autoRemove.vcli.internal.enabled }}
    {{- $vcNamespace := .Release.Namespace }}
    {{- $vcReleaseName := "varnish-controller" }}
    {{- $vcClusterDomain := .Values.server.agent.autoRemove.vcli.internal.clusterDomain }}
    {{- if not (empty .Values.server.agent.autoRemove.vcli.internal.namespace) }}
    {{- $vcNamespace = .Values.server.agent.autoRemove.vcli.internal.namespace }}
    {{- end }}
    {{- if not (empty .Values.server.agent.autoRemove.vcli.internal.releaseName) }}
    {{- $vcReleaseName = .Values.server.agent.autoRemove.vcli.internal.releaseName }}
    {{- end }}
    - name: VARNISH_CONTROLLER_CLI_ENDPOINT
      value: "http{{ if .Values.server.agent.autoRemove.vcli.internal.https }}s{{ end }}://{{ $vcReleaseName }}-apigw.{{ $vcNamespace }}.svc.{{ $vcClusterDomain }}{{ if or (and .Values.server.agent.autoRemove.vcli.internal.https (not (eq (toString .Values.server.agent.autoRemove.vcli.internal.port) "443"))) (and (not .Values.server.agent.autoRemove.vcli.internal.https) (not (eq (toString .Values.server.agent.autoRemove.vcli.internal.port) "80"))) }}:{{ .Values.server.agent.autoRemove.vcli.internal.port }}{{ end }}"
    {{- else if and (not .Values.server.agent.autoRemove.vcli.internal.enabled) (not (empty .Values.server.agent.autoRemove.vcli.externalAddress)) }}
    - name: VARNISH_CONTROLLER_CLI_ENDPOINT
      value: {{ .Values.server.agent.autoRemove.vcli.externalAddress | quote }}
    {{- else }}
    {{- fail "Either 'server.agent.autoRemove.vcli.internal.enabled' or 'server.agent.autoRemove.vcli.externalAddress' must be set" }}
    {{- end }}
    {{- if .Values.server.agent.autoRemove.vcli.insecure }}
    - name: VARNISH_CONTROLLER_CLI_INSECURE
      value: "true"
    {{- end }}
    - name: VARNISH_CONTROLLER_CLI_USERNAME
      value: {{ .Values.server.agent.autoRemove.vcli.username | quote }}
    {{- if not (empty .Values.server.agent.autoRemove.vcli.password) }}
    - name: VARNISH_CONTROLLER_CLI_PASSWORD
      valueFrom:
        secretKeyRef:
          name: {{ include "varnish-common.agentCredentialsName" . | quote }}
          key: vcli-password
    {{- else if not (empty .Values.server.agent.autoRemove.vcli.passwordFrom) }}
    - name: VARNISH_CONTROLLER_CLI_PASSWORD
      valueFrom:
        secretKeyRef:
          name: {{ .Values.server.agent.autoRemove.vcli.passwordFrom.name | quote }}
          key: {{ .Values.server.agent.autoRemove.vcli.passwordFrom.key | quote }}
    {{- else }}
    {{- fail "Either 'server.agent.autoRemove.vcli.password' or 'server.agent.autoRemove.vcli.passwordFrom' must be set" }}
    {{- end }}
    {{- if (include "varnish-common.agentEnabled" .) }}
    {{- include "varnish-common.agentNameEnv" . | nindent 4 }}
    {{- end }}
    {{- if .Values.server.agent.autoRemove.vcli.extraEnvs }}
    {{- include "varnish-common.toEnv" (merge (dict "envs" .Values.server.agent.autoRemove.vcli.extraEnvs) .) | nindent 4 }}
    {{- end }}
  {{- include "varnish-common.resources" (merge (dict "section" "server.agent.autoRemove.vcli") .) | nindent 2 }}
  volumeMounts:
    - name: {{ .Release.Name }}-config-shared
      mountPath: /etc/varnish/shared
    {{- if .Values.server.agent.autoRemove.vcli.extraVolumeMounts }}
    {{- $tp := kindOf .Values.server.agent.autoRemove.vcli.extraVolumeMounts }}
    {{- if eq $tp "string" }}
    {{- tpl .Values.server.agent.autoRemove.vcli.extraVolumeMounts . | trim | nindent 4 }}
    {{- else }}
    {{- toYaml .Values.server.agent.autoRemove.vcli.extraVolumeMounts | nindent 4 }}
    {{- end }}
    {{- end }}
  lifecycle:
    preStop:
      exec:
        command:
          - /bin/sh
          - -c
          - |
            remove_agent() {
              deadline={{ include "varnish-common.vcliPreStopDeadline" . }}
              start=$(date +%s)
              logged_in=false
              while true; do
                if [ $(( $(date +%s) - start )) -ge "${deadline}" ]; then
                  echo >&2 "Giving up after ${deadline} seconds: ${VARNISH_CONTROLLER_AGENT_NAME} was not removed from Varnish Controller"
                  exit 0
                fi
                if [ "${logged_in}" != true ]; then
                  if vcli login; then
                    logged_in=true
                  else
                    echo >&2 "Waiting for Varnish Controller API (login failed)..."
                    sleep 1
                    continue
                  fi
                fi
                echo >&2 "Waiting for Varnish Controller Agent to shutdown..."
                if vcli agent list -f "name=${VARNISH_CONTROLLER_AGENT_NAME},state=3" 2>/dev/null; then
                  agentId=$(vcli agent list --csv -f "name=${VARNISH_CONTROLLER_AGENT_NAME},state=3" | tail -n1 | cut -d, -f1)
                  echo "Removing ${VARNISH_CONTROLLER_AGENT_NAME} from Varnish Controller"
                  vcli agent delete -y "${agentId}"
                  break
                fi
                sleep 1
              done
            }
{{- if .Values.server.shareProcessNamespace }}
            # With a shared process namespace PID 1 is not this container:
            # the output of the hook cannot be sent to the container's log.
            remove_agent
{{- else }}
            # A preStop hook's output is not kept by Kubernetes: send it to the
            # container's own output when that is possible.
            if ( : >/proc/1/fd/2 ) 2>/dev/null; then
              remove_agent >/proc/1/fd/1 2>/proc/1/fd/2
            else
              remove_agent
            fi
{{- end }}
{{- end }}
{{- end }}

{{/*
Declares the Varnish extra container
*/}}
{{- define "varnish-common.extraContainers" -}}
{{- if .Values.server.extraContainers }}
{{- $tp := kindOf .Values.server.extraContainers }}
{{- if eq $tp "string" }}
  {{- tpl .Values.server.extraContainers . | trim | nindent 0 }}
{{- else }}
  {{- toYaml .Values.server.extraContainers | nindent 0 }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Declares the Varnish init containers
*/}}
{{- define "varnish-common.initContainers" -}}
{{- $msePersistenceEnabled := and (include "varnish-common.mseEnabled" .) .Values.server.mse.persistence.enabled }}
{{- $mse4PersistenceEnabled := and (include "varnish-common.mse4Enabled" .) .Values.server.mse4.persistence.enabled }}
initContainers:
  - name: {{ .Chart.Name }}-secret
    {{- include "varnish-common.securityContext" (merge (dict "section" "server") .) | nindent 4 }}
    {{- include "varnish-common.image" (merge (dict "image" .Values.server.image) .) | nindent 4 }}
    {{- include "varnish-common.resources" (merge (dict "section" "server") .) | nindent 4 }}
    {{- /* 0644, like the Secret volume of 1.11: containers running as another user read it even without an fsGroup */}}
    command:
      - sh
      - -c
      - umask 022; test -s /etc/varnish/shared/secret || head -c 32 /dev/urandom > /etc/varnish/shared/secret
    volumeMounts:
      - name: {{ .Release.Name }}-config-shared
        mountPath: /etc/varnish/shared
{{- if $msePersistenceEnabled }}
  - name: mse-config
    {{- include "varnish-common.securityContext" (merge (dict "section" "server") .) | nindent 4 }}
    {{- include "varnish-common.image" (merge (dict "image" .Values.server.image) .) | nindent 4 }}
    {{- include "varnish-common.resources" (merge (dict "section" "server") .) | nindent 4 }}
    command:
     - /bin/busybox
     - sh
     - -c
     - mkfs.mse -c /etc/varnish/mse.conf || mkfs.mse -c /etc/varnish/mse.conf -r
    volumeMounts:
     - name: {{ .Release.Name }}-mse
       mountPath: {{ .Values.server.mse.persistence.mountPath }}
     - name: {{ .Release.Name }}-config-mse
       mountPath: /etc/varnish/mse.conf
       subPath: mse.conf
{{- end }}
{{- if $mse4PersistenceEnabled }}
  - name: mse4-config
    {{- include "varnish-common.securityContext" (merge (dict "section" "server") .) | nindent 4 }}
    {{- include "varnish-common.image" (merge (dict "image" .Values.server.image) .) | nindent 4 }}
    {{- include "varnish-common.resources" (merge (dict "section" "server") .) | nindent 4 }}
    command:
     - mkfs.mse4
     - -c
     - /etc/varnish/mse4.conf
     - configure
    volumeMounts:
     - name: {{ .Release.Name }}-mse4
       mountPath: {{ .Values.server.mse4.persistence.mountPath }}
     - name: {{ .Release.Name }}-config-mse4
       mountPath: /etc/varnish/mse4.conf
       subPath: mse4.conf
{{- end }}
{{- if and (include "varnish-common.agentEnabled" .) .Values.server.initAgent.enabled }}
  - name: init-agent
    image: {{ .Values.global.initContainer.image | default "busybox"}}:{{ .Values.global.initContainer.tag | default "1.36"}}
    command:
      - /bin/sh
      - -c
      - |
        set -e
        ln -sf \
            /var/lib/varnish-controller/varnish-controller-agent/"${VARNISH_CONTROLLER_AGENT_NAME}" \
            /etc/varnish/shared/agent
    {{- include "varnish-common.securityContext" (merge (dict "section" "server.initAgent") .) | nindent 4 }}
    {{- include "varnish-common.resources" (merge (dict "section" "server.initAgent") .) | nindent 4 }}
    env:
      {{- include "varnish-common.agentNameEnv" . | nindent 6 }}
    volumeMounts:
      - name: {{ .Release.Name }}-config-shared
        mountPath: /etc/varnish/shared
      {{- if .Values.server.initAgent.extraVolumeMounts }}
      {{- $tp := kindOf .Values.server.initAgent.extraVolumeMounts }}
      {{- if eq $tp "string" }}
      {{- tpl .Values.server.initAgent.extraVolumeMounts . | trim | nindent 6 }}
      {{- else }}
      {{- toYaml .Values.server.initAgent.extraVolumeMounts | nindent 6 }}
      {{- end }}
      {{- end }}
{{- end }}
{{- if .Values.server.extraInitContainers }}
  {{- $tp := kindOf .Values.server.extraInitContainers }}
  {{- if eq $tp "string" }}
    {{- tpl .Values.server.extraInitContainers . | trim | nindent 2 }}
  {{- else }}
    {{- toYaml .Values.server.extraInitContainers | nindent 2 }}
  {{- end }}
{{- end }}
{{- end }}
