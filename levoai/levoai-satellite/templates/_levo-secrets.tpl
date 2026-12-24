{{- /* Vendored: byte-identical in every Levo chart; platform-services' levoai-platform chart is
       the source (scripts/test_levo_secrets_tpl_identical.sh). Every helper takes the root context. */ -}}

{{- define "levo.secrets.values" -}}
{{- $g := default dict (get (.Values | toYaml | fromYaml) "global") -}}
{{- $l := default dict (get $g "levo") -}}
{{- toYaml (default dict (get $l "secrets")) -}}
{{- end -}}

{{- define "levo.secrets.provider" -}}
{{- $p := toString (default "kubernetes" (get (include "levo.secrets.values" . | fromYaml) "provider")) -}}
{{- if not (has $p (list "kubernetes" "external")) -}}
{{- fail (printf "global.levo.secrets.provider must be one of: kubernetes, external (got %s)" $p) -}}
{{- end -}}
{{- $p -}}
{{- end -}}

{{- define "levo.secrets.dir" -}}
{{- default "/levo/secrets" (get (include "levo.secrets.values" . | fromYaml) "dir") -}}
{{- end -}}

{{- define "levo.secrets.external" -}}
{{- if eq (include "levo.secrets.provider" .) "external" }}true{{ end -}}
{{- end -}}

{{- /* Env entries for a container: the dir in external mode or when a volume is set; strict and
       required only in external mode. Renders nothing by default. */ -}}
{{- define "levo.secrets.env" -}}
{{- $s := include "levo.secrets.values" . | fromYaml -}}
{{- $external := include "levo.secrets.external" . -}}
{{- if or $external $s.volume -}}
- name: LEVOAI_SECRETS_DIR
  value: {{ include "levo.secrets.dir" . | quote }}
{{- with $s.envFile }}
- name: LEVOAI_SECRETS_ENV_FILE
  value: {{ . | quote }}
{{- end }}
{{- end }}
{{- if $external }}
{{- $strict := true -}}
{{- if hasKey $s "strict" }}{{ $strict = $s.strict }}{{ end -}}
{{- $required := default list (get (default dict .Values.secrets) "required") }}
- name: LEVOAI_SECRETS_STRICT
  value: {{ toString $strict | lower | quote }}
{{- with $required }}
- name: LEVOAI_SECRETS_REQUIRED
  value: {{ join "," . | quote }}
{{- end }}
{{- end -}}
{{- end -}}

{{- /* The levo-secrets volume, only when global.levo.secrets.volume is set (either mode). */ -}}
{{- define "levo.secrets.volume" -}}
{{- with get (include "levo.secrets.values" . | fromYaml) "volume" -}}
- name: levo-secrets
{{ toYaml . | indent 2 }}
{{- end -}}
{{- end -}}

{{- define "levo.secrets.volumeMount" -}}
{{- $s := include "levo.secrets.values" . | fromYaml -}}
{{- if $s.volume -}}
- name: levo-secrets
  mountPath: {{ include "levo.secrets.dir" . | quote }}
  readOnly: true
{{- end -}}
{{- end -}}

{{- /* (dict "root" $ "paths" (dict "<value.path>" "<FILE_NAME>")): fails in external mode if any
       path is set, so a secret never arrives through Helm values. */ -}}
{{- define "levo.secrets.assertNoInline" -}}
{{- if include "levo.secrets.external" .root -}}
{{- $values := .root.Values | toYaml | fromYaml -}}
{{- range $path := keys .paths | sortAlpha -}}
{{- $v := $values -}}
{{- range splitList "." $path -}}
{{- if kindIs "map" $v }}{{ $v = get $v . }}{{ else }}{{ $v = "" }}{{ end -}}
{{- end -}}
{{- if not (empty $v) -}}
{{- fail (printf "%s must not be set when global.levo.secrets.provider=external; deliver it as file %s" $path (get $.paths $path)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "levo.secrets.assertNoSecretMounts" -}}
{{- if include "levo.secrets.external" . -}}
{{- $values := .Values | toYaml | fromYaml -}}
{{- $global := default dict (get (default dict (get $values "global")) "levo") -}}
{{- range $path, $v := dict "secretMounts" (get $values "secretMounts") "global.levo.secretMounts" (get $global "secretMounts") "extraEnvVarsSecret" (get $values "extraEnvVarsSecret") -}}
{{- if $v -}}
{{- fail (printf "%s must not be set when global.levo.secrets.provider=external; deliver its files through global.levo.secrets.volume or extraVolumes" $path) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /* "true" when a volume (map) mounts a Secret directly or through a projected source. */ -}}
{{- define "levo.secrets.isSecretVolume" -}}
{{- if kindIs "map" . -}}
{{- if hasKey . "secret" }}true{{ end -}}
{{- $projected := get . "projected" -}}
{{- if kindIs "map" $projected -}}
{{- range $src := default list (get $projected "sources") -}}
{{- if and (kindIs "map" $src) (hasKey $src "secret") }}true{{ end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /* (dict "root" $ "paths" (list "<value.path>" ...)): fails in external mode on any listed volume,
       or global.levo.secrets.volume, that mounts a Secret; an external render carries none (R2). */ -}}
{{- define "levo.secrets.assertNoSecretVolumes" -}}
{{- if include "levo.secrets.external" .root -}}
{{- if include "levo.secrets.isSecretVolume" (get (include "levo.secrets.values" .root | fromYaml) "volume") -}}
{{- fail "global.levo.secrets.volume is a secret volume, which is not allowed when global.levo.secrets.provider=external; use a csi, emptyDir or other non-secret volume" -}}
{{- end -}}
{{- $values := .root.Values | toYaml | fromYaml -}}
{{- range $path := .paths -}}
{{- $v := $values -}}
{{- range splitList "." $path -}}
{{- if kindIs "map" $v }}{{ $v = get $v . }}{{ else }}{{ $v = list }}{{ end -}}
{{- end -}}
{{- if kindIs "slice" $v -}}
{{- range $i, $vol := $v -}}
{{- if include "levo.secrets.isSecretVolume" $vol -}}
{{- fail (printf "%s[%d] (%s) is a secret volume, which is not allowed when global.levo.secrets.provider=external; deliver its files through global.levo.secrets.volume" $path $i (toString (default "" (get $vol "name")))) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
