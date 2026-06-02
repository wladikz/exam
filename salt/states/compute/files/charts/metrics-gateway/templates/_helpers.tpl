{{- define "metrics-gateway.name" -}}
metrics-gateway
{{- end -}}

{{- define "metrics-gateway.fullname" -}}
{{ include "metrics-gateway.name" . }}
{{- end -}}
