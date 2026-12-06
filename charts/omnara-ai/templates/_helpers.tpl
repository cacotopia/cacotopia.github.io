{{/* Chart name */}}
{{- define "omnara.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/* Release-qualified name */}}
{{- define "omnara.fullname" -}}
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

{{/* Chart label */}}
{{- define "omnara.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/* Standard labels */}}
{{- define "omnara.labels" -}}
helm.sh/chart: {{ include "omnara.chart" . }}
{{ include "omnara.selectorLabels" . }}
app.kubernetes.io/version: {{ .Values.image.tag | default .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{/* Pod selector labels */}}
{{- define "omnara.selectorLabels" -}}
app.kubernetes.io/name: {{ include "omnara.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/* Image for a component: component=migrations|api|worker|maintenance|web */}}
{{- define "omnara.image" -}}
{{- printf "%s/omnara-%s:%s" .Values.image.registry .component (.Values.image.tag | default .Chart.AppVersion) -}}
{{- end -}}

{{/* Name of the Secret holding credentials */}}
{{- define "omnara.secretName" -}}
{{- default (printf "%s-secrets" (include "omnara.fullname" .)) .Values.secrets.existingSecret -}}
{{- end -}}

{{/* Public API URL, defaults to publicUrl + /api/v1 */}}
{{- define "omnara.publicApiUrl" -}}
{{- if .Values.publicApiUrl -}}
{{- .Values.publicApiUrl -}}
{{- else -}}
{{- printf "%s/api/v1" (trimSuffix "/" .Values.publicUrl) -}}
{{- end -}}
{{- end -}}

{{/* Name of the shared memory PVC / existing claim */}}
{{- define "omnara.memoryClaimName" -}}
{{- default (printf "%s-memory" (include "omnara.fullname" .)) .Values.memory.existingClaim -}}
{{- end -}}

{{- define "omnara.memoryVolume" -}}
- name: memory
  persistentVolumeClaim:
    claimName: {{ include "omnara.memoryClaimName" . }}
{{- end -}}

{{- define "omnara.memoryVolumeMount" -}}
- name: memory
  mountPath: {{ .Values.memory.mountPath }}
  {{- with .Values.memory.subPath }}
  subPath: {{ . }}
  {{- end }}
{{- end -}}

{{/* envFrom blocks shared by every control-plane process */}}
{{- define "omnara.configEnvFrom" -}}
- configMapRef:
    name: {{ include "omnara.fullname" . }}-config
{{- end -}}

{{- define "omnara.secretEnvFrom" -}}
- secretRef:
    name: {{ include "omnara.secretName" . }}
{{- end -}}

{{/* Hook jobs run before chart resources exist: inline values, or reference an existing Secret */}}
{{- define "omnara.hookEnvValue" -}}
{{- if .Root.Values.secrets.existingSecret -}}
valueFrom:
  secretKeyRef:
    name: {{ include "omnara.secretName" .Root }}
    key: {{ .Key }}
{{- else -}}
value: {{ .Value | quote }}
{{- end -}}
{{- end -}}

{{/*
Fail-fast value validation. Emits nothing on success; abits render with the
full list of problems instead of producing a deployment that only fails at
runtime. Skipped entirely when secrets.existingSecret is provided (the external
secret owner is then responsible for the required keys).
*/}}
{{- define "omnara.validateValues" -}}
{{- if not .Values.secrets.existingSecret -}}
{{- $problems := list -}}
{{- if not .Values.secrets.secretEncryptionKeys -}}
{{- $problems = concat $problems (list "secrets.secretEncryptionKeys is required (openssl rand -base64 32, shape {\"v1\":\"<base64>\"})") -}}
{{- end -}}
{{- if not .Values.secrets.secretEncryptionActiveKeyId -}}
{{- $problems = concat $problems (list "secrets.secretEncryptionActiveKeyId is required (e.g. \"v1\", must match a key in secretEncryptionKeys)") -}}
{{- end -}}
{{- if not .Values.secrets.skillDownloadSigningKey -}}
{{- $problems = concat $problems (list "secrets.skillDownloadSigningKey is required (openssl rand -base64 32, identical on api and worker)") -}}
{{- end -}}
{{- if not .Values.secrets.databaseUrl -}}
{{- $problems = concat $problems (list "secrets.databaseUrl is required") -}}
{{- else if contains "CHANGE-ME" .Values.secrets.databaseUrl -}}
{{- $problems = concat $problems (list "secrets.databaseUrl still contains the CHANGE-ME placeholder; set a real connection string") -}}
{{- end -}}
{{- if .Values.secrets.blobS3.endpoint -}}
{{- if not .Values.secrets.blobS3.accessKeyId -}}
{{- $problems = concat $problems (list "secrets.blobS3.accessKeyId is required when blobS3.endpoint is set (RustFS/MinIO)") -}}
{{- end -}}
{{- if not .Values.secrets.blobS3.secretAccessKey -}}
{{- $problems = concat $problems (list "secrets.blobS3.secretAccessKey is required when blobS3.endpoint is set (RustFS/MinIO)") -}}
{{- end -}}
{{- end -}}
{{- if .Values.autoscaling.enabled -}}
{{- if not .Values.api.resources.requests.cpu -}}
{{- $problems = concat $problems (list "api.resources.requests.cpu is required when autoscaling.enabled=true (HPA scales on CPU utilization)") -}}
{{- end -}}
{{- if not .Values.worker.resources.requests.cpu -}}
{{- $problems = concat $problems (list "worker.resources.requests.cpu is required when autoscaling.enabled=true (HPA scales on CPU utilization)") -}}
{{- end -}}
{{- end -}}
{{- if $problems -}}
{{- fail (printf "omnara chart value validation failed:\n  - %s\nSet the values above, or set secrets.existingSecret to an externally managed Secret." (join "\n  - " $problems)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
