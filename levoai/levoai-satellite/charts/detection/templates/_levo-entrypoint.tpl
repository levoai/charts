{{- /* External mode: export the allowlisted secrets from files (env wins), enforce strict/required, then run
       the image's own entrypoint. Values are only ever read with cat, never evaluated. */ -}}
{{- define "levoai-detection.levo.entrypoint" -}}
- /bin/sh
- -ec
- |
  d="${LEVOAI_SECRETS_DIR:-{{ include "levo.secrets.dir" . }}}"
  {{- include "levoai-satellite.secrets.readFn" . | nindent 2 }}
  for n in {{ include "levoai-detection.levo.secretNames" . }}; do
    if [ -z "$(printenv "$n" || true)" ] && [ -s "$d/$n" ]; then levo_read "$d/$n"; export "$n=$lv"; fi
  done
  if [ "${LEVOAI_SECRETS_STRICT:-}" = true ]; then
    for n in $(printf '%s' "${LEVOAI_SECRETS_REQUIRED:-}" | tr ',' ' '); do
      v="$(printenv "$n" || true)"
      [ -n "$v" ] || {
        echo "levo-secrets: required secret $n is missing (checked environment $n, file $d/$n)" >&2; exit 78; }
      case "$v" in {{ include "levoai-detection.levo.insecureValues" . }})
        echo "levo-secrets: required secret $n has an insecure default value" >&2; exit 78;; esac
    done
    unset v
  fi
  exec /entrypoint.detection.sh "$@"
- detection
{{- end -}}

{{- define "levoai-detection.levo.secretNames" -}}
LEVOAI_AUTH_KEY REFRESH_TOKEN{{ if .Values.global.useRabbitmq }} RABBITMQ_USERNAME RABBITMQ_PASSWORD{{ end }}
{{- end -}}


{{- /* Mirrors secret_resolver._INSECURE_VALUES; a chart test keeps the two in sync. */ -}}
{{- define "levoai-detection.levo.insecureValues" -}}
{{- $v := list "randomsecret" "changeme" "change_me" "secret" "password" "postgres" "minio" "minio123" "minioadmin" "local-secret" "123456" "llm-test-key" -}}
{{- range $i, $x := $v }}{{ if $i }}|{{ end }}'{{ $x }}'{{ end -}}
{{- end -}}
