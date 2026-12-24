{{- /* Satellite-specific helpers for global.levo.secrets.provider=external and the per-workload
       extension points. Every helper takes the subchart root context and renders nothing by default. */ -}}

{{- /* env: and volumeMounts: for a Levo init container that has neither. extraVolumeMounts are
       included so a secrets volume supplied there (e.g. CSI at the secrets dir) is visible too. */ -}}
{{- define "levoai-satellite.secrets.containerFields" -}}
{{- with include "levo.secrets.env" . }}
env:
  {{- . | nindent 2 }}
{{- end }}
{{- with include "levoai-satellite.volumeMounts" . }}
volumeMounts:
  {{- . | nindent 2 }}
{{- end }}
{{- end -}}

{{- /* The levo-secrets mount plus extraVolumeMounts, for the main container. */ -}}
{{- define "levoai-satellite.volumeMounts" -}}
{{- $out := list -}}
{{- with include "levo.secrets.volumeMount" . }}{{ $out = append $out . }}{{ end -}}
{{- with .Values.extraVolumeMounts }}{{ $out = append $out (toYaml .) }}{{ end -}}
{{- join "\n" $out -}}
{{- end -}}

{{- define "levoai-satellite.volumes" -}}
{{- $out := list -}}
{{- with include "levo.secrets.volume" . }}{{ $out = append $out . }}{{ end -}}
{{- with .Values.extraVolumes }}{{ $out = append $out (toYaml .) }}{{ end -}}
{{- join "\n" $out -}}
{{- end -}}

{{- /* extraInitContainers / extraContainers, as list entries. */ -}}
{{- define "levoai-satellite.extraInitContainers" -}}
{{- with .Values.extraInitContainers }}{{ toYaml . }}{{ end -}}
{{- end -}}

{{- define "levoai-satellite.extraContainers" -}}
{{- with .Values.extraContainers }}{{ toYaml . }}{{ end -}}
{{- end -}}

{{- /* (dict "global" <guarded global.podAnnotations> "root" $ "own" (dict ...)): the workload's
       podAnnotations win over global ones, and the chart's own (checksums) win over both. */ -}}
{{- define "levoai-satellite.podAnnotations" -}}
{{- $ann := deepCopy .global -}}
{{- $ann = $ann | mustMerge (deepCopy (.root.Values.podAnnotations | default dict)) -}}
{{- $ann = $ann | mustMerge .own -}}
{{- with $ann }}{{ toYaml . }}{{ end -}}
{{- end -}}

{{- /* ServiceAccount for charts without serviceAccount.create (dict "root" $ "name" <workload name>):
       a name alone selects an existing SA; annotations make the chart render one. */ -}}
{{- define "levoai-satellite.serviceAccountName" -}}
{{- $sa := .root.Values.serviceAccount | default dict -}}
{{- if $sa.annotations }}{{ default .name $sa.name }}{{ else if $sa.name }}{{ $sa.name }}{{ end -}}
{{- end -}}

{{- define "levoai-satellite.serviceAccount" -}}
{{- $sa := .root.Values.serviceAccount | default dict -}}
{{- if $sa.annotations }}
apiVersion: v1
kind: ServiceAccount
metadata:
  name: {{ default .name $sa.name }}
  labels:
    app: {{ .name }}
    release: {{ .root.Release.Name }}
  annotations:
    {{- toYaml $sa.annotations | nindent 4 }}
{{- end }}
{{- end -}}

{{- /* POSIX sh levo_read FILE: sets $lv to the file without one trailing \n or \r\n, matching the resolver.
       Values spanning several lines are kept byte for byte. A missing, unreadable or empty file exits 78. */ -}}
{{- define "levoai-satellite.secrets.readFn" -}}
nl='
'
cr="$(printf '\r')"
levo_read() {
  [ -f "$1" ] || { echo "levo-secrets: secret file $1 is not a regular file" >&2; exit 78; }
  v="$(cat "$1" && printf x)" || { echo "levo-secrets: secret file $1 cannot be read" >&2; exit 78; }
  v="${v%x}"
  t="${v%"$nl"}"
  case "$t" in *"$nl"*) lv="$v"; return ;; esac
  if [ "$t" != "$v" ]; then t="${t%"$cr"}"; fi
  lv="$t"
  [ -n "$lv" ] || { echo "levo-secrets: secret file $1 is empty" >&2; exit 78; }
}
{{- end -}}

{{- /* wait-for-rabbitmq init container. External mode reads the credentials from the secrets
       directory and sends them as a Basic header, so a ':' or '@' in the password still works. */ -}}
{{- define "levoai-satellite.waitForRabbitmq" -}}
{{- if include "levo.secrets.external" . -}}
- name: wait-for-rabbitmq
  image: {{ default .Values.image.registry .Values.global.imageRegistry }}/{{ .Values.global.busyboxImage }}
  {{- include "levoai-satellite.secrets.containerFields" . | nindent 2 }}
  command:
    - sh
    - -c
    - |
      d="${LEVOAI_SECRETS_DIR:-{{ include "levo.secrets.dir" . }}}"
      for n in RABBITMQ_USERNAME RABBITMQ_PASSWORD; do
        [ -r "$d/$n" ] || { echo "levo-secrets: required secret $n is missing (checked file $d/$n)" >&2; exit 78; }
      done
      {{- include "levoai-satellite.secrets.readFn" . | nindent 6 }}
      levo_read "$d/RABBITMQ_USERNAME"; u="$lv"
      levo_read "$d/RABBITMQ_PASSWORD"; p="$lv"
      auth="$(printf '%s:%s' "$u" "$p" | base64 | tr -d '\n')"
      until wget -qO- --header "Authorization: Basic $auth" http://levoai-rabbitmq:15672/api/health/checks/virtual-hosts > /dev/null 2>&1; do echo waiting for rabbitmq; sleep 2; done
{{- else -}}
- name: wait-for-rabbitmq
  image: {{ default .Values.image.registry .Values.global.imageRegistry }}/{{ .Values.global.busyboxImage }}
  env:
    - name: RABBITMQ_USERNAME
      valueFrom:
        secretKeyRef:
          name: levoai-rabbitmq-auth
          key: rabbitmq-username
    - name: RABBITMQ_PASSWORD
      valueFrom:
        secretKeyRef:
          name: levoai-rabbitmq-auth
          key: rabbitmq-password
  command: [ 'sh', '-c', 'until wget -qO- http://$RABBITMQ_USERNAME:$RABBITMQ_PASSWORD@levoai-rabbitmq:15672/api/health/checks/virtual-hosts &> /dev/null; do echo waiting for rabbitmq; sleep 2; done;' ]
{{- end -}}
{{- end -}}

{{- /* Fails the render on any value that would put a secret in a Secret, ConfigMap, args or env. */ -}}
{{- /* (dict "root" $ "path" "a.b"): the list at that value path as a parsed list; a tpl string is rendered and
       parsed first, so flow style and quoted keys check the same as block style. */ -}}
{{- define "levoai-satellite.valueList" -}}
{{- $v := .root.Values -}}
{{- range $k := splitList "." .path -}}{{- if kindIs "map" $v -}}{{- $v = index $v $k -}}{{- else -}}{{- $v = nil -}}{{- end -}}{{- end -}}
{{- if kindIs "string" $v -}}{{- $v = fromYamlArray (tpl $v .root) -}}{{- end -}}
{{- toJson (dict "items" ($v | default list)) -}}
{{- end -}}

{{- /* (dict "root" $ "prefix" <name> "paths" (list ...)): fail when a container or env list at one of the value
       paths pulls env from a Kubernetes Secret. The message is fixed by contract 1k6098mkgmx §C11. */ -}}
{{- define "levoai-satellite.assertNoSecretRefs" -}}
{{- range $path := .paths -}}
{{- range $i, $c := (include "levoai-satellite.valueList" (dict "root" $.root "path" $path) | fromJson).items -}}
{{- $c = $c | default dict -}}
{{- $ref := "" -}}
{{- range $e := $c.envFrom | default list -}}{{- if ($e | default dict).secretRef -}}{{- $ref = "envFrom.secretRef" -}}{{- end -}}{{- end -}}
{{- range $e := $c.env | default list -}}
{{- if and (not $ref) (($e | default dict).valueFrom | default dict).secretKeyRef -}}{{- $ref = "env.valueFrom.secretKeyRef" -}}{{- end -}}
{{- end -}}
{{- if and (not $ref) ($c.valueFrom | default dict).secretKeyRef -}}{{- $ref = "valueFrom.secretKeyRef" -}}{{- end -}}
{{- if $ref -}}
{{- fail (printf "%s%s[%d] (%s) uses %s, which is not allowed when global.levo.secrets.provider=external; deliver the secret as a file in global.levo.secrets.dir" $.prefix $path $i ($c.name | default "") $ref) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /* (dict "root" $ "prefix" <name> "paths" (list ...)): levo.secrets.assertNoSecretVolumes checks list values;
       Bitnami subcharts also accept a tpl string, which is parsed and checked here. */ -}}
{{- define "levoai-satellite.assertNoStringSecretVolumes" -}}
{{- range $path := .paths -}}
{{- $v := $.root.Values -}}
{{- range $k := splitList "." $path -}}{{- if kindIs "map" $v -}}{{- $v = index $v $k -}}{{- else -}}{{- $v = nil -}}{{- end -}}{{- end -}}
{{- if kindIs "string" $v -}}
{{- range $i, $vol := (include "levoai-satellite.valueList" (dict "root" $.root "path" $path) | fromJson).items -}}
{{- $vol = $vol | default dict -}}
{{- $projected := false -}}
{{- if kindIs "map" $vol -}}
{{- range $src := (($vol.projected | default dict).sources | default list) -}}{{- if (($src | default dict).secret) -}}{{- $projected = true -}}{{- end -}}{{- end -}}
{{- end -}}
{{- if or (and (kindIs "map" $vol) $vol.secret) $projected -}}
{{- fail (printf "%s%s[%d] is a secret volume; it must not be set when global.levo.secrets.provider=external" $.prefix $path $i) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "levoai-satellite.assertExternalSecrets" -}}
{{- if include "levo.secrets.external" . -}}
{{- include "levo.secrets.assertNoSecretMounts" . -}}
{{- include "levo.secrets.assertNoSecretVolumes" (dict "root" . "paths" (list "extraVolumes")) -}}
{{- include "levoai-satellite.assertNoSecretRefs" (dict "root" . "prefix" "" "paths" (list "extraInitContainers" "extraContainers")) -}}
{{- include "levo.secrets.assertNoInline" (dict "root" . "paths" (dict "global.levoai_config_override.onprem-api.refresh-token" "REFRESH_TOKEN" "key" "LEVOAI_AUTH_KEY")) -}}
{{- $dp := .Values.global.decryptionPipeline | default dict -}}
{{- if $dp.enabled -}}
{{- fail "global.decryptionPipeline.enabled must be false when global.levo.secrets.provider=external: its key is mounted from a Kubernetes Secret (global.decryptionPipeline.existingKeySecret)" -}}
{{- end -}}
{{- if ((.Values.global.caBundle | default dict).secretName) -}}
{{- fail "global.caBundle.secretName must be empty when global.levo.secrets.provider=external: it mounts a Kubernetes Secret; use global.caBundle.configMapName" -}}
{{- end -}}
{{- range $field := list "env" "extraEnvVars" -}}
{{- range $i, $e := index $.Values $field | default list -}}
{{- if ((($e | default dict).valueFrom | default dict).secretKeyRef) -}}
{{- fail (printf "%s[%d] (%s) must not use secretKeyRef when global.levo.secrets.provider=external; deliver it as file %s" $field $i $e.name $e.name) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
