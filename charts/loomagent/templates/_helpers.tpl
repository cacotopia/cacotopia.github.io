{{/*
Expand the name of the chart.
*/}}
{{- define "loomagent.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Create a default fully qualified app name. The length is capped at 48 in
validation so that suffixes such as -backend-data remain below 63 characters.
*/}}
{{- define "loomagent.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "loomagent.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "loomagent.labels" -}}
helm.sh/chart: {{ include "loomagent.chart" . }}
{{ include "loomagent.selectorLabels" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end -}}

{{- define "loomagent.selectorLabels" -}}
app.kubernetes.io/name: {{ include "loomagent.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "loomagent.componentLabels" -}}
{{ include "loomagent.labels" .root }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{- define "loomagent.imagePullSecrets" -}}
{{- with .Values.imagePullSecrets }}
imagePullSecrets:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "loomagent.podSecurityContext" -}}
{{- with .Values.podSecurityContext }}
securityContext:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/*
Global scheduling, with optional component-specific overrides.
*/}}
{{- define "loomagent.scheduling" -}}
{{- $global := .root.Values -}}
{{- $local := .component | default dict -}}
{{- $nodeSelector := $local.nodeSelector | default $global.nodeSelector -}}
{{- $tolerations := $local.tolerations | default $global.tolerations -}}
{{- $affinity := $local.affinity | default $global.affinity -}}
{{- with $nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $tolerations }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $affinity }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/*
Component names.
*/}}
{{- define "loomagent.backendName" -}}{{ printf "%s-backend" (include "loomagent.fullname" .) | trunc 63 | trimSuffix "-" }}{{- end -}}
{{- define "loomagent.frontendName" -}}{{ printf "%s-frontend" (include "loomagent.fullname" .) | trunc 63 | trimSuffix "-" }}{{- end -}}
{{- define "loomagent.mysqlName" -}}{{ printf "%s-mysql" (include "loomagent.fullname" .) | trunc 63 | trimSuffix "-" }}{{- end -}}
{{- define "loomagent.redisName" -}}{{ printf "%s-redis" (include "loomagent.fullname" .) | trunc 63 | trimSuffix "-" }}{{- end -}}
{{- define "loomagent.minioName" -}}{{ printf "%s-minio" (include "loomagent.fullname" .) | trunc 63 | trimSuffix "-" }}{{- end -}}
{{- define "loomagent.qdrantName" -}}{{ printf "%s-qdrant" (include "loomagent.fullname" .) | trunc 63 | trimSuffix "-" }}{{- end -}}

{{- define "loomagent.secretName" -}}
{{- .Values.secrets.existingSecret | default (printf "%s-secrets" (include "loomagent.fullname" .)) -}}
{{- end -}}

{{- define "loomagent.mysqlHost" -}}
{{- if .Values.mysql.enabled -}}
{{- include "loomagent.mysqlName" . -}}
{{- else -}}
{{- .Values.mysql.host | required "mysql.host is required when mysql.enabled=false" -}}
{{- end -}}
{{- end -}}

{{- define "loomagent.redisHost" -}}
{{- if .Values.redis.enabled -}}
{{- include "loomagent.redisName" . -}}
{{- else -}}
{{- .Values.redis.host | required "redis.host is required when redis.enabled=false" -}}
{{- end -}}
{{- end -}}

{{- define "loomagent.qdrantHost" -}}
{{- if .Values.qdrant.enabled -}}
{{- include "loomagent.qdrantName" . -}}
{{- else -}}
{{- .Values.qdrant.host | required "qdrant.host is required when qdrant.enabled=false" -}}
{{- end -}}
{{- end -}}

{{- define "loomagent.minioEndpoint" -}}
{{- if .Values.minio.enabled -}}
{{- printf "http://%s:%v" (include "loomagent.minioName" .) .Values.minio.apiPort -}}
{{- else -}}
{{- .Values.minio.endpoint | required "minio.endpoint is required when minio.enabled=false" | trimSuffix "/" -}}
{{- end -}}
{{- end -}}

{{/*
Render an image reference. Backend/frontend tags fall back to appVersion;
the data-service images have concrete tags in values.yaml.
*/}}
{{- define "loomagent.image" -}}
{{- $image := index .root.Values.images .component -}}
{{- $repository := $image.repository | required (printf "images.%s.repository must not be empty" .component) -}}
{{- $tag := $image.tag | default .root.Chart.AppVersion -}}
{{- printf "%s:%s" $repository $tag -}}
{{- end -}}

{{- define "loomagent.claimName" -}}
{{- $persistence := index .root.Values.persistence .component -}}
{{- if $persistence.existingClaim -}}
{{- $persistence.existingClaim -}}
{{- else -}}
{{- printf "%s-%s" (include "loomagent.fullname" .root) .suffix | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "loomagent.secretChecksum" -}}
{{- if .Values.secrets.existingSecret -}}
{{- printf "existing:%s" .Values.secrets.existingSecret | sha256sum -}}
{{- else -}}
{{- toYaml .Values.secrets | sha256sum -}}
{{- end -}}
{{- end -}}
