{{- /* Levo modification: global.levo.secrets.provider=external support for the official rabbitmq image.
       Credentials come from files in LEVOAI_SECRETS_DIR, never from a Kubernetes Secret. */ -}}

{{- define "rabbitmq.levo.assertExternal" -}}
{{- if include "levo.secrets.external" . -}}
{{- $bad := dict "auth.tls.enabled" .Values.auth.tls.enabled "auth.password" .Values.auth.password "auth.erlangCookie" .Values.auth.erlangCookie "extraEnvVarsSecret" .Values.extraEnvVarsSecret "extraSecrets" .Values.extraSecrets "serviceBindings.enabled" .Values.serviceBindings.enabled "loadDefinition.enabled" .Values.loadDefinition.enabled "initScriptsSecret" .Values.initScriptsSecret "ldap.enabled" .Values.ldap.enabled "configurationExistingSecret" .Values.configurationExistingSecret "advancedConfiguration" .Values.advancedConfiguration "advancedConfigurationExistingSecret" .Values.advancedConfigurationExistingSecret "extraConfigurationExistingSecret" .Values.extraConfigurationExistingSecret "ingress.enabled" .Values.ingress.enabled "command" .Values.command -}}
{{- range $path := keys $bad | sortAlpha -}}
{{- if index $bad $path -}}
{{- fail (printf "rabbitmq.%s must be unset when global.levo.secrets.provider=external: it renders or reads a Kubernetes Secret (or replaces the secrets-file entrypoint)" $path) -}}
{{- end -}}
{{- end -}}
{{- include "levo.secrets.assertNoSecretMounts" . -}}
{{- include "levo.secrets.assertNoSecretVolumes" (dict "root" . "paths" (list "extraVolumes")) -}}
{{- include "levoai-satellite.assertNoSecretRefs" (dict "root" . "prefix" "rabbitmq." "paths" (list "initContainers" "sidecars")) -}}
{{- include "levoai-satellite.assertNoStringSecretVolumes" (dict "root" . "prefix" "rabbitmq." "paths" (list "extraVolumes")) -}}
{{- range $path := list "configuration" "extraConfiguration" -}}
{{- $_ := include "rabbitmq.levo.allowedConf" (dict "root" $ "path" $path) -}}
{{- end -}}
{{- $drop := list "RABBITMQ_DEFAULT_USER" "RABBITMQ_DEFAULT_PASS" "RABBITMQ_ERLANG_COOKIE" -}}
{{- range $i, $e := .Values.extraEnvVars | default list -}}
{{- if and ((($e | default dict).valueFrom | default dict).secretKeyRef) (not (has $e.name $drop)) -}}
{{- fail (printf "rabbitmq.extraEnvVars[%d] (%s) must not use secretKeyRef when global.levo.secrets.provider=external; deliver it as file %s" $i $e.name $e.name) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /* The ConfigMap carries only allow-listed non-secret rabbitmq.conf keys; comments and blank lines are dropped. */ -}}
{{- define "rabbitmq.levo.allowedConf" -}}
{{- $allow := `^(loopback_users|listeners|tcp_listen_options|heartbeat|frame_max|channel_max|connection_max|handshake_timeout|consumer_timeout|max_message_size|default_vhost|default_permissions|default_user_tags|disk_free_limit|vm_memory_high_watermark|vm_memory_high_watermark_paging_ratio|vm_memory_calculation_strategy|total_memory_available_override_value|queue_master_locator|default_queue_type|cluster_formation|cluster_partition_handling|cluster_name|collect_statistics_interval|log|management\.tcp|management\.path_prefix|prometheus\.tcp|prometheus\.return_per_object_metrics|deprecated_features)(\.[A-Za-z0-9_.$-]+)?$` -}}
{{- $raw := index .root.Values .path | default "" -}}
{{- $text := include "common.tplvalues.render" (dict "value" $raw "context" .root) -}}
{{- $out := list -}}
{{- range $i, $line := splitList "\n" $text -}}
{{- $l := trim $line -}}
{{- if and $l (not (regexMatch `^[#%]` $l)) -}}
{{- $key := regexFind `^[A-Za-z0-9_.$-]+` $l -}}
{{- if or (not (regexMatch `^[A-Za-z0-9_.$-]+\s*=` $l)) (regexMatch `(?i)(pass|secret|cookie|token|credential)|://[^/\s]*@` $l) (not (regexMatch $allow $key)) -}}
{{- fail (printf "rabbitmq.%s line %d is not an allowed non-secret rabbitmq.conf setting when global.levo.secrets.provider=external; deliver credentials as files in global.levo.secrets.dir" $.path (add1 $i)) -}}
{{- end -}}
{{- $out = append $out $l -}}
{{- end -}}
{{- end -}}
{{- join "\n" $out -}}
{{- end -}}

{{- /* extraEnvVars without the three credential refs, which the entrypoint wrapper reads from files instead. */ -}}
{{- define "rabbitmq.levo.extraEnvVars" -}}
{{- $drop := list "RABBITMQ_DEFAULT_USER" "RABBITMQ_DEFAULT_PASS" "RABBITMQ_ERLANG_COOKIE" -}}
{{- $out := list -}}
{{- range $e := .Values.extraEnvVars | default list -}}
{{- if not (has $e.name $drop) -}}
{{- $out = append $out $e -}}
{{- end -}}
{{- end -}}
{{- with $out }}{{ include "common.tplvalues.render" (dict "value" . "context" $) }}{{ end -}}
{{- end -}}

{{- define "rabbitmq.levo.entrypoint" -}}
- /bin/sh
- -ec
- |
  d="${LEVOAI_SECRETS_DIR:-{{ include "levo.secrets.dir" . }}}"
  for n in RABBITMQ_USERNAME RABBITMQ_PASSWORD RABBITMQ_ERLANG_COOKIE; do
    [ -r "$d/$n" ] || { echo "levo-secrets: required secret $n is missing (checked file $d/$n)" >&2; exit 78; }
  done
  {{- include "levoai-satellite.secrets.readFn" . | nindent 2 }}
  levo_read "$d/RABBITMQ_USERNAME"; RABBITMQ_DEFAULT_USER="$lv"
  levo_read "$d/RABBITMQ_PASSWORD"; RABBITMQ_DEFAULT_PASS="$lv"
  levo_read "$d/RABBITMQ_ERLANG_COOKIE"; cookie="$lv"
  export RABBITMQ_DEFAULT_USER RABBITMQ_DEFAULT_PASS
  umask 077
  rm -f "$HOME/.erlang.cookie"
  printf '%s' "$cookie" > "$HOME/.erlang.cookie"; unset cookie
  chmod 0400 "$HOME/.erlang.cookie"
  [ "$#" -gt 0 ] || set -- rabbitmq-server
  exec docker-entrypoint.sh "$@"
- rabbitmq
{{- end -}}
