{{/*
global.proxy and global.caBundle: reaching Levo through a corporate proxy, including one that
inspects SSL. Included by the satellite, tagger, ion and testrunner subcharts; each takes
(dict "global" .Values.global ...).
*/}}

{{/* "true" when global.caBundle names a Secret or ConfigMap, else empty. */}}
{{- define "levoai-satellite.caBundle.enabled" -}}
{{- $ca := index (.global | default dict) "caBundle" | default dict -}}
{{- if and $ca.secretName $ca.configMapName -}}
{{- fail "global.caBundle: set secretName or configMapName, not both" -}}
{{- end -}}
{{- if or $ca.secretName $ca.configMapName -}}true{{- end -}}
{{- end -}}

{{- define "levoai-satellite.caBundle.volume" -}}
{{- $ca := index (.global | default dict) "caBundle" | default dict -}}
- name: levoai-ca-bundle
  {{- if $ca.secretName }}
  secret:
    secretName: {{ $ca.secretName | quote }}
  {{- else }}
  configMap:
    name: {{ $ca.configMapName | quote }}
  {{- end }}
    items:
      - key: {{ $ca.key | default "ca-bundle.pem" | quote }}
        path: ca-bundle.pem
{{- end -}}

{{/* A directory mount, not subPath, so a rotated Secret or ConfigMap reaches running pods. */}}
{{- define "levoai-satellite.caBundle.volumeMount" -}}
- name: levoai-ca-bundle
  mountPath: /etc/levo/ca
  readOnly: true
{{- end -}}

{{/*
Env entries for global.proxy and global.caBundle. Args: global; sslCertFile (also set SSL_CERT_FILE:
the Satellite image's GraphQL client uses urllib, which ignores REQUESTS_CA_BUNDLE); skip (names the
workload already sets, which win). skip is matched case-insensitively: urllib prefers https_proxy over
HTTPS_PROXY, so a workload setting either spelling must drop both generated ones.
*/}}
{{- define "levoai-satellite.outboundEnv" -}}
{{- $proxy := index (.global | default dict) "proxy" | default dict -}}
{{- $env := dict -}}
{{- if $proxy.httpsProxy -}}
{{- $_ := set $env "HTTPS_PROXY" $proxy.httpsProxy -}}
{{- $_ := set $env "https_proxy" $proxy.httpsProxy -}}
{{- end -}}
{{- if $proxy.httpProxy -}}
{{- $_ := set $env "HTTP_PROXY" $proxy.httpProxy -}}
{{- $_ := set $env "http_proxy" $proxy.httpProxy -}}
{{- end -}}
{{- if or $proxy.httpsProxy $proxy.httpProxy -}}
{{- $noProxy := "localhost,127.0.0.1,.svc,.cluster.local,levoai-rabbitmq,levoai-kafka,levoai-satellite,levoai-tagger,levoai-collector,levoai-ion,levoai-haproxy" -}}
{{- if $proxy.noProxy -}}
{{- $noProxy = printf "%s,%s" $noProxy $proxy.noProxy -}}
{{- end -}}
{{- $_ := set $env "NO_PROXY" $noProxy -}}
{{- $_ := set $env "no_proxy" $noProxy -}}
{{- end -}}
{{- if include "levoai-satellite.caBundle.enabled" . -}}
{{- $_ := set $env "REQUESTS_CA_BUNDLE" "/etc/levo/ca/ca-bundle.pem" -}}
{{- if .sslCertFile -}}
{{- $_ := set $env "SSL_CERT_FILE" "/etc/levo/ca/ca-bundle.pem" -}}
{{- end -}}
{{- end -}}
{{- $skip := list -}}
{{- range ($.skip | default list) -}}
{{- $skip = append $skip (lower .) -}}
{{- end -}}
{{- range $name := keys $env | sortAlpha -}}
{{- if not (has (lower $name) $skip) }}
- name: {{ $name }}
  value: {{ index $env $name | quote }}
{{- end -}}
{{- end -}}
{{- end -}}
