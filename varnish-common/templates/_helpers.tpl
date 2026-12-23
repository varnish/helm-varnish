{{/* vim: set filetype=mustache: */}}

{{/*
Expand the name of the chart.
*/}}
{{- define "varnish-common.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "varnish-common.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "varnish-common.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Returns "true" when rendering the Varnish Enterprise flavor of the chart, as
set by the "flavor" annotation in Chart.yaml. Enterprise-only
values (cluster, mse, mse4, agent, initAgent, licenseSecret, baseUrl,
global.natsServer) are absent from the Varnish Cache values, so they must only
be read behind this check or one of the predicates below.
*/}}
{{- define "varnish-common.isEnterprise" -}}
{{- if eq (index (.Chart.Annotations | default dict) "flavor") "enterprise" }}true{{ end }}
{{- end }}

{{- define "varnish-common.clusterEnabled" -}}
{{- if and (include "varnish-common.isEnterprise" .) .Values.cluster.enabled }}true{{ end }}
{{- end }}

{{- define "varnish-common.agentEnabled" -}}
{{- if and (include "varnish-common.isEnterprise" .) .Values.server.agent.enabled }}true{{ end }}
{{- end }}

{{/*
Name of the Secret holding the agent credentials given as plain values.
*/}}
{{- define "varnish-common.agentCredentialsName" -}}
{{ include "varnish-common.fullname" . }}-agent-credentials
{{- end }}

{{/*
Returns, as JSON, the agent credentials given as plain values, by key of the
agent-credentials Secret. Only the ones a container reads: {} without the
agent, and no vcli password without the vcli container. Fails when the private
token is given both as a value and as a Secret reference. Varnish Enterprise
only.
*/}}
{{- define "varnish-common.agentCredentials" -}}
{{- $credentials := dict }}
{{- if include "varnish-common.agentEnabled" . }}
{{- $agent := .Values.server.agent }}
{{- $tokenFrom := $agent.privateTokenFrom | default dict }}
{{- if and (not (empty $agent.privateToken)) (or $tokenFrom.name $tokenFrom.key) }}
{{- fail "Only one of 'server.agent.privateToken' and 'server.agent.privateTokenFrom' can be set" }}
{{- end }}
{{- if ne (empty $tokenFrom.name) (empty $tokenFrom.key) }}
{{- fail "'server.agent.privateTokenFrom' needs both 'name' and 'key'" }}
{{- end }}
{{- if not (empty $agent.privateToken) }}
{{- $_ := set $credentials "private-token" (toString $agent.privateToken) }}
{{- end }}
{{- if and (eq $agent.autoRemove.method "vcli") (not (empty $agent.autoRemove.vcli.password)) }}
{{- $_ := set $credentials "vcli-password" (toString $agent.autoRemove.vcli.password) }}
{{- end }}
{{- end }}
{{- toJson $credentials }}
{{- end }}

{{/*
Port the chart-managed probes target: HTTP when enabled, else TLS. Empty without a listener.
*/}}
{{- define "varnish-common.probePort" -}}
{{- if .Values.server.http.enabled }}{{ .Values.server.http.port }}{{ else if .Values.server.tls.enabled }}{{ .Values.server.tls.port }}{{ end }}
{{- end }}

{{/*
The Service exposes http when both the listener and server.service.http.enabled are on.
*/}}
{{- define "varnish-common.serviceHttpEnabled" -}}
{{- if and .Values.server.http.enabled .Values.server.service.http.enabled }}true{{ end }}
{{- end }}

{{/*
The Service exposes https when the TLS listener is on and either
server.service.https.enabled is set or TLS is the only listener.
*/}}
{{- define "varnish-common.serviceHttpsEnabled" -}}
{{- if and .Values.server.tls.enabled (or .Values.server.service.https.enabled (not .Values.server.http.enabled)) }}true{{ end }}
{{- end }}

{{/*
Scheme to reach Varnish through the Service: http when it exposes it, else
https. Empty when the Service is disabled or exposes neither.
*/}}
{{- define "varnish-common.serviceScheme" -}}
{{- if .Values.server.service.enabled }}
{{- if include "varnish-common.serviceHttpEnabled" . }}http{{ else if include "varnish-common.serviceHttpsEnabled" . }}https{{ end }}
{{- end }}
{{- end }}

{{/*
Port of the Service for varnish-common.serviceScheme. A headless Service has
the port of the listener, as in service.yaml.
*/}}
{{- define "varnish-common.servicePort" -}}
{{- $service := .Values.server.service }}
{{- $headless := and (eq ($service.type | default "ClusterIP" | toString) "ClusterIP") (eq (toString $service.clusterIP) "None") }}
{{- $scheme := include "varnish-common.serviceScheme" . }}
{{- if eq $scheme "http" }}{{ ternary .Values.server.http.port $service.http.port $headless }}
{{- else if eq $scheme "https" }}{{ ternary .Values.server.tls.port $service.https.port $headless }}
{{- end }}
{{- end }}

{{/*
MSE is enabled by default ("-") unless MSE4 is enabled.
*/}}
{{- define "varnish-common.mseEnabled" -}}
{{- if include "varnish-common.isEnterprise" . }}
{{- if or (and (eq (kindOf .Values.server.mse.enabled) "bool") .Values.server.mse.enabled) (and (eq (kindOf .Values.server.mse.enabled) "string") (eq .Values.server.mse.enabled "-") (not .Values.server.mse4.enabled)) }}true{{ end }}
{{- end }}
{{- end }}

{{- define "varnish-common.mse4Enabled" -}}
{{- if and (include "varnish-common.isEnterprise" .) .Values.server.mse4.enabled }}true{{ end }}
{{- end }}

{{/*
Returns "true" when the value given as context is neither null nor an empty
string. Unlike a plain "if", zero and false count as set.
*/}}
{{- define "varnish-common.isSet" -}}
{{- if and (not (kindIs "invalid" .)) (ne (toString .) "") }}true{{ end }}
{{- end }}

{{/*
Returns the address of the Varnish management interface, falling back to
"127.0.0.1" when 'server.admin.address' is null or empty.
*/}}
{{- define "varnish-common.adminAddress" -}}
{{- if include "varnish-common.isSet" .Values.server.admin.address }}{{ .Values.server.admin.address }}{{ else }}127.0.0.1{{ end }}
{{- end }}

{{/*
Returns the port of the Varnish management interface, falling back to 6082
when 'server.admin.port' is null or empty.
*/}}
{{- define "varnish-common.adminPort" -}}
{{- if include "varnish-common.isSet" .Values.server.admin.port }}{{ .Values.server.admin.port }}{{ else }}6082{{ end }}
{{- end }}

{{/*
Sets up the Varnish image and its overrides (if any)
*/}}
{{- define "varnish-common.image" }}
{{- $base := .base | default dict }}
{{- $image := .image | default dict }}
image: "{{- if eq $image.repository "-" -}}{{ $base.repository }}{{ else }}{{ $image.repository }}{{ end }}:{{- if eq $image.tag "-" }}{{ default .Chart.AppVersion $base.tag }}{{ else }}{{ default $.Chart.AppVersion $image.tag }}{{ end }}"
imagePullPolicy: {{ if eq $image.pullPolicy "-" }}{{ $base.pullPolicy }}{{ else }}{{ $image.pullPolicy }}{{ end }}
{{- end }}

{{/*
Converts size string (e.g. 10Mi or 10M) to a number
*/}}
{{- define "varnish-common.sizeStrToNumber" -}}
{{- $sizeStr := toString .sizeStr -}}
{{- $size := atoi (mustRegexFind "[0-9]+" $sizeStr) }}
{{- if not $size -}}
{{- fail (print "Failed to parse the storage size: " $sizeStr " -> " $size) }}
{{- end -}}
{{- $multiplier := 1 -}}
{{- if hasSuffix "Pi" $sizeStr -}}
{{- $multiplier = mul 1024 1024 1024 1024 1024 -}}
{{- else if hasSuffix "P" $sizeStr -}}
{{- $multiplier = mul 1000 1000 1000 1000 1000 -}}
{{- else if hasSuffix "Ti" $sizeStr -}}
{{- $multiplier = mul 1024 1024 1024 1024 -}}
{{- else if hasSuffix "T" $sizeStr -}}
{{- $multiplier = mul 1000 1000 1000 1000 -}}
{{- else if hasSuffix "Gi" $sizeStr -}}
{{- $multiplier = mul 1024 1024 1024 -}}
{{- else if hasSuffix "G" $sizeStr -}}
{{- $multiplier = mul 1000 1000 1000 -}}
{{- else if hasSuffix "Mi" $sizeStr -}}
{{- $multiplier = mul 1024 1024 -}}
{{- else if hasSuffix "M" $sizeStr -}}
{{- $multiplier = mul 1000 1000 -}}
{{- else if hasSuffix "Ki" $sizeStr -}}
{{- $multiplier = mul 1024 -}}
{{- else if hasSuffix "K" $sizeStr -}}
{{- $multiplier = mul 1000 -}}
{{- else if not (mustRegexFind "^[0-9]+$" $sizeStr) -}}
{{- fail (print "Unknown storage size suffix: " $sizeStr) -}}
{{- end -}}
{{- mul $size $multiplier -}}
{{- end }}

{{/*
Converts size string (e.g. 10Mi or 10M) or a percentage to a number.
*/}}
{{- define "varnish-common.sizeStrPercentToNumber" -}}
{{- $sizeStr := toString .sizeStr -}}
{{- if hasSuffix "%" $sizeStr -}}
{{- $percent := atoi (mustRegexFind "[0-9]+" $sizeStr) }}
{{- $baseSize := .baseSize -}}
{{- if not $percent -}}
{{- fail (print "Failed to parse the storage size: " $sizeStr " -> " $percent) }}
{{- end -}}
{{- div (mul $baseSize $percent) 100 -}}
{{- else -}}
{{- include "varnish-common.sizeStrToNumber" (merge (dict "sizeStr" $sizeStr)) -}}
{{- end -}}
{{- end }}

{{/*
Sets up the NATS server
*/}}
{{- define "varnish-common.natsServer" }}
{{- $natsAddress := "" }}
{{- $internalNats := false }}
{{- $tp := kindOf .Values.global.natsServer.internal.enabled }}
{{- if .Values.global.natsServer.internal.enabled }}
{{- $natsNamespace := .Release.Namespace }}
{{- $natsReleaseName := "varnish-controller" }}
{{- $internalNats = true }}
{{- if not (eq .Values.global.natsServer.internal.namespace "") }}
{{- $natsNamespace = .Values.global.natsServer.internal.namespace }}
{{- end }}
{{- if not (eq .Values.global.natsServer.internal.releaseName "") }}
{{- $natsReleaseName = .Values.global.natsServer.internal.releaseName }}
{{- end }}
{{- $natsAddress = printf "%s-nats.%s.svc.%s:4222" $natsReleaseName $natsNamespace .Values.global.natsServer.internal.clusterDomain }}
{{- else }}
{{- $natsAddress = .Values.global.natsServer.externalAddress }}
{{- end }}
{{- if eq $natsAddress "" }}
{{ fail "Either 'global.natsServer.internal.enabled' or 'global.natsServer.externalAddress' must be set" }}
{{- end }}
{{- if $internalNats }}
- name: VARNISH_CONTROLLER_NATS_USER
  value: varnish-controller
- name: VARNISH_CONTROLLER_NATS_HOST
  value: {{ $natsAddress | quote }}
- name: VARNISH_CONTROLLER_NATS_PASS
  valueFrom:
    secretKeyRef:
      name: {{ .Values.global.natsServer.internal.passwordFrom.name | quote }}
      key: {{ .Values.global.natsServer.internal.passwordFrom.key | quote }}
- name: VARNISH_CONTROLLER_NATS_SERVER
  value: "$(VARNISH_CONTROLLER_NATS_USER):$(VARNISH_CONTROLLER_NATS_PASS)@$(VARNISH_CONTROLLER_NATS_HOST)"
{{- else }}
- name: VARNISH_CONTROLLER_NATS_SERVER
  value: {{ $natsAddress | quote }}
{{- end }}
{{- end }}

{{/*
Sets extra envs from either an array, an object, or a string.
*/}}
{{- define "varnish-common.toEnv" }}
{{- $tp := kindOf .envs }}
{{- if eq $tp "string" }}
{{- tpl .envs . | trim | nindent 0 }}
{{- else if eq $tp "map" }}
{{- range $k, $v := .envs }}
- name: {{ $k | quote }}
  value: {{ $v | quote }}
{{- end }}
{{- else if eq $tp "slice" }}
{{- .envs | toYaml }}
{{- end }}
{{- end }}

{{/*
Declares the YAML field: <section>.<fieldKey> merged with global.<fieldKey> and
the chart's extraFieldValues, the first one winning. The values are copied
before the merge, so .Values is left untouched.
Fails when <section>.<fieldKey> or global.<fieldKey> changes a key of "protected".
An empty or null value there is not a change: the merge ignores it and the
chart's value is used.
*/}}
{{- define "varnish-common.toYamlField" }}
{{- $section := default "server" .section }}
{{- $fieldName := .fieldName }}
{{- $fieldKey := default $fieldName .fieldKey }}
{{- $sectionValue := .Values }}
{{- range $s := (splitList "." $section) }}
{{- $sectionValue = (get $sectionValue $s) }}
{{- end }}
{{- $sources := list
  (dict "path" (printf "%s.%s" $section $fieldKey) "value" (get $sectionValue $fieldKey))
  (dict "path" (printf "global.%s" $fieldKey) "value" (get .Values.global $fieldKey))
  (dict "value" .extraFieldValues) }}
{{- $fieldValue := dict }}
{{- range $source := $sources }}
{{- $value := $source.value }}
{{- if eq (kindOf $value) "string" }}
{{- $value = (fromYaml (tpl $value $)) }}
{{- end }}
{{- if not (empty $value) }}
{{- if $source.path }}
{{- range $k, $v := (default dict $.protected) }}
{{- if and (not (empty (get $value $k))) (ne (toString (get $value $k)) (toString $v)) }}
{{- fail (printf "'%s' cannot set '%s', it is managed by the chart" $source.path $k) }}
{{- end }}
{{- end }}
{{- end }}
{{- $fieldValue = (merge $fieldValue (deepCopy $value)) }}
{{- end }}
{{- end }}
{{- if not (empty $fieldValue) }}
{{- (dict $fieldName $fieldValue) | toYaml }}
{{- end }}
{{- end }}

{{/*
Stringifies a number, without the float notation YAML integers get (1000000 -> "1000000", not "1e+06").
*/}}
{{- define "varnish-common.intString" }}
{{- if and (kindIs "float64" .) (eq . (floor .)) }}
{{- int64 . }}
{{- else }}
{{- . }}
{{- end }}
{{- end }}

{{/*
Validates the cluster configuration and declares the environment variables
consumed by cluster_auto_dns.vcl. Varnish Enterprise only.
*/}}
{{- define "varnish-common.clusterEnv" }}
{{- $cluster := .Values.cluster }}
{{- if not .Values.server.http.enabled }}
{{- fail "'server.http.enabled' must be true for clustering to work" }}
{{- end }}
{{- if not (kindIs "bool" $cluster.trace) }}
{{- fail (printf "cluster.trace must be a boolean, got '%v'" $cluster.trace) }}
{{- end }}
{{- $primaries := "" }}
{{- if not (kindIs "invalid" $cluster.primaries) }}
{{- $primaries = include "varnish-common.intString" $cluster.primaries }}
{{- end }}
{{- if and (ne $primaries "") (or (not (regexMatch "^[0-9]+$" $primaries)) (lt (atoi $primaries) 1)) }}
{{- fail (printf "cluster.primaries must be a strictly positive integer, got '%s'" $primaries) }}
{{- end }}
{{- $fallback := "" }}
{{- if not (kindIs "invalid" $cluster.fallback) }}
{{- $fallback = include "varnish-common.intString" $cluster.fallback }}
{{- end }}
{{- if and (ne $fallback "") (not (regexMatch "^[0-9]+$" $fallback)) }}
{{- fail (printf "cluster.fallback must be a positive integer, got '%s'" $fallback) }}
{{- end }}
{{- $extraEnvs := .Values.server.extraEnvs }}
{{- if kindIs "string" $extraEnvs }}
{{- $extraEnvs = fromYamlArray (tpl $extraEnvs .) }}
{{- end }}
{{- $extraEnvNames := list }}
{{- if kindIs "map" $extraEnvs }}
{{- $extraEnvNames = keys $extraEnvs }}
{{- else if kindIs "slice" $extraEnvs }}
{{- range $extraEnvs }}
{{- if kindIs "map" . }}
{{- $extraEnvNames = append $extraEnvNames (toString .name) }}
{{- end }}
{{- end }}
{{- end }}
{{- range $extraEnvNames }}
{{- if hasPrefix "VARNISH_CLUSTER_" . }}
{{- fail (printf "server.extraEnvs: '%s' is managed by the chart when cluster.enabled is true, use the cluster.* values instead" .) }}
{{- end }}
{{- end }}
- name: VARNISH_CLUSTER_TOKEN
  valueFrom:
    secretKeyRef:
      {{- if $cluster.secretName }}
      name: {{ $cluster.secretName }}
      {{- else }}
      name: {{ include "varnish-common.fullname" . }}-cluster-secret
      {{- end }}
      key: token
- name: VARNISH_CLUSTER_PEER_DOMAIN
  {{- if $cluster.headlessServiceName }}
  value: "{{ $cluster.headlessServiceName }}:{{ .Values.server.http.port }}"
  {{- else }}
  value: "{{ include "varnish-common.fullname" . }}-peers:{{ .Values.server.http.port }}"
  {{- end }}
{{- if $cluster.trace }}
- name: VARNISH_CLUSTER_TRACE
  value: "true"
{{- end }}
{{- if ne $primaries "" }}
- name: VARNISH_CLUSTER_PRIMARIES
  value: {{ $primaries | quote }}
{{- end }}
{{- if ne $fallback "" }}
- name: VARNISH_CLUSTER_FALLBACK
  value: {{ $fallback | quote }}
{{- end }}
{{- end }}

{{/*
Returns server.workDir as a string, or "" when it is null or empty.
*/}}
{{- define "varnish-common.workDir" -}}
{{- if include "varnish-common.isSet" .Values.server.workDir }}{{ toString .Values.server.workDir }}{{ end }}
{{- end }}

{{/*
Declares the env var named .name holding the varnishd working directory
(-n) for sidecars and scripts. "-" uses the pod name, an empty
server.workDir declares nothing as varnishd then runs without -n.
Takes a dict with "name" and "Values".
*/}}
{{- define "varnish-common.workDirEnv" -}}
{{- $workDir := include "varnish-common.workDir" . }}
{{- if eq $workDir "-" }}
- name: {{ .name }}
  valueFrom:
    fieldRef:
      fieldPath: metadata.name
{{- else if not (eq $workDir "") }}
- name: {{ .name }}
  value: "{{ $workDir }}"
{{- end }}
{{- end }}

{{/*
Declares VARNISH_CONTROLLER_AGENT_NAME. The release name is used only when
server.agent.useReleaseName is set and the release can only have one Pod:
server.replicas is 1, autoscaling is disabled and server.kind is not
DaemonSet. Otherwise the Pod name is used. Every container that reads the
agent name or the agent directory must use this helper so that they all agree.
*/}}
{{- define "varnish-common.agentNameEnv" -}}
{{- if and .Values.server.agent.useReleaseName (eq (toString .Values.server.replicas) "1") (not .Values.server.autoscaling.enabled) (ne .Values.server.kind "DaemonSet") -}}
- name: VARNISH_CONTROLLER_AGENT_NAME
  value: {{ .Release.Name | quote }}
{{- else -}}
- name: VARNISH_CONTROLLER_AGENT_NAME
  valueFrom:
    fieldRef:
      fieldPath: metadata.name
{{- end }}
{{- end }}
