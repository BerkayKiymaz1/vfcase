{{- define "app.name" -}}
{{- required "metadata.name zorunlu" .Values.metadata.name -}}
{{- end -}}

{{- define "app.labels" -}}
app.kubernetes.io/name: {{ include "app.name" . }}
app.kubernetes.io/part-of: {{ .Values.metadata.team | default "unknown" }}
app.kubernetes.io/managed-by: platform
platform.example.com/environment: {{ .Values.environment }}
platform.example.com/type: {{ .Values.spec.type }}
{{- end -}}

{{- define "app.selector" -}}
app.kubernetes.io/name: {{ include "app.name" . }}
{{- end -}}

{{- define "app.type" -}}
{{- $t := index .Values.platform.types .Values.spec.type -}}
{{- if not $t -}}{{- fail (printf "bilinmeyen spec.type: %s" .Values.spec.type) -}}{{- end -}}
{{- toYaml $t -}}
{{- end -}}

{{/* Kaynaklar: spec.resources (uzman override) > size tablosu */}}
{{- define "app.resources" -}}
{{- if .Values.spec.resources -}}
{{- toYaml .Values.spec.resources -}}
{{- else -}}
{{- $s := index .Values.platform.sizes .Values.spec.size -}}
{{- if not $s -}}{{- fail (printf "bilinmeyen spec.size: %s" .Values.spec.size) -}}{{- end -}}
requests:
  cpu: {{ $s.cpu }}
  memory: {{ $s.memoryRequest }}
limits:
  cpu: {{ $s.cpu }}
  memory: {{ $s.memoryLimit }}
{{- end -}}
{{- end -}}

{{/* Replica: spec.replicas (ortam override) > spec.environments.<env>.replicas > 1 */}}
{{- define "app.replicas" -}}
{{- $envCfg := index (.Values.spec.environments | default dict) .Values.environment | default dict -}}
{{- .Values.spec.replicas | default $envCfg.replicas | default 1 -}}
{{- end -}}

{{- define "app.host" -}}
{{ include "app.name" . }}.{{ .Values.environment }}.{{ .Values.platform.baseDomain }}
{{- end -}}
