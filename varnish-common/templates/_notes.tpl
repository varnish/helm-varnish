{{/*
Text printed after the banner of NOTES.txt: the workload, how to reach Varnish
through its Service, and where the documentation is. It is a named template so
that the unit tests can render it, as "helm template" leaves NOTES.txt out.
*/}}
{{- define "varnish-common.notes" -}}
{{- $fullname := include "varnish-common.fullname" . }}
{{- $ns := .Release.Namespace }}
{{- $service := .Values.server.service }}
{{- $type := $service.type | default "ClusterIP" | toString }}
{{- $scheme := include "varnish-common.serviceScheme" . }}
{{- $port := include "varnish-common.servicePort" . }}
{{- $curl := ternary "curl -i" "curl -ik" (eq $scheme "http") }}
{{- $localPort := ternary "8080" "8443" (eq $scheme "http") -}}
Varnish runs as the {{ .Values.server.kind }} "{{ $fullname }}" in the namespace "{{ $ns }}":

  kubectl get {{ lower .Values.server.kind }} {{ $fullname }} --namespace {{ $ns }}
{{- if $service.enabled }}

It is exposed by the {{ $type }} Service "{{ $fullname }}".
{{- if $scheme }}
{{- if eq $type "NodePort" }}
To reach it through a node:

  export NODE_PORT=$(kubectl get service {{ $fullname }} --namespace {{ $ns }} -o jsonpath='{.spec.ports[?(@.name=="{{ $scheme }}")].nodePort}')
{{- if eq ($service.externalTrafficPolicy | default "" | toString) "Local" }}
  # 'server.service.externalTrafficPolicy' is Local: only the nodes that run a Varnish Pod answer.
  export NODE_IP=$(kubectl get pods --namespace {{ $ns }} --selector app.kubernetes.io/name={{ include "varnish-common.name" . }},app.kubernetes.io/instance={{ .Release.Name }} --field-selector status.phase=Running -o jsonpath='{.items[0].status.hostIP}')
{{- else }}
  export NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[0].address}')
{{- end }}
  # An IPv6 address goes in brackets in a URL.
  case "$NODE_IP" in *:*) NODE_IP="[$NODE_IP]" ;; esac
  {{ $curl }} "{{ $scheme }}://$NODE_IP:$NODE_PORT/"
{{- else if eq $type "LoadBalancer" }}
To reach it through the load balancer, once it has an address (this can
take a few minutes, and some providers give a hostname rather than an IP:
read ".hostname" then):

  export SERVICE_IP=$(kubectl get service {{ $fullname }} --namespace {{ $ns }} -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
  case "$SERVICE_IP" in *:*) SERVICE_IP="[$SERVICE_IP]" ;; esac
  {{ $curl }} "{{ $scheme }}://$SERVICE_IP:{{ $port }}/"
{{- else if and (eq $scheme "http") .Values.server.http.podIP }}
Varnish only listens on the IP address of its Pod ('server.http.podIP'), so
"kubectl port-forward" cannot reach it. From a Pod of the cluster:

  {{ $curl }} {{ $scheme }}://{{ $fullname }}.{{ $ns }}.svc:{{ $port }}/
{{- else }}
To reach it from your machine:

  kubectl port-forward service/{{ $fullname }} --namespace {{ $ns }} {{ $localPort }}:{{ $port }}
  {{ $curl }} {{ $scheme }}://127.0.0.1:{{ $localPort }}/
{{- end }}

To check that Varnish answers through the Service, once its Pods are ready:

  helm test {{ .Release.Name }} --namespace {{ $ns }}
{{- end }}
{{- end }}

Documentation: {{ if include "varnish-common.isEnterprise" . }}https://docs.varnish-software.com/varnish-helm/varnish-enterprise/{{ else }}https://github.com/varnish/helm-varnish/blob/main/varnish-cache/README.md{{ end }}
{{- end }}
