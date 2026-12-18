{{/*
Fail-fast value validation. Renders nothing on success and aborts with the
full list of problems otherwise. Skipped entirely when the chart is disabled.
*/}}
{{- define "crewai.validateValues" -}}
{{- if .Values.enabled -}}
{{- $problems := list -}}
{{- if .Values.autoscaling.enabled -}}
{{- $cpu := (.Values.resources.requests | default dict).cpu -}}
{{- if not $cpu -}}
{{- $problems = concat $problems (list "resources.requests.cpu is required when autoscaling.enabled=true (HPA scales on CPU utilization)") -}}
{{- end -}}
{{- end -}}
{{- if and (not .Values.serviceAccount.create) (not .Values.serviceAccount.name) -}}
{{- $problems = concat $problems (list "serviceAccount.name must reference an existing ServiceAccount when serviceAccount.create=false") -}}
{{- end -}}
{{- if $problems -}}
{{- fail (printf "crewai chart value validation failed:\n  - %s" (join "\n  - " $problems)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
