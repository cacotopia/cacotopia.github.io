{{/*
Expand the name of the chart.
*/}}
{{- define "new-api.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "new-api.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "new-api.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "new-api.labels" -}}
helm.sh/chart: {{ include "new-api.chart" . }}
{{ include "new-api.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "new-api.selectorLabels" -}}
app.kubernetes.io/name: {{ include "new-api.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "new-api.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "new-api.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/*
Image reference; image.tag defaults to Chart.AppVersion.
*/}}
{{- define "new-api.image" -}}
{{- $tag := .Values.image.tag | default .Chart.AppVersion -}}
{{- if .Values.image.registry }}
{{- printf "%s/%s:%s" .Values.image.registry .Values.image.repository $tag }}
{{- else }}
{{- printf "%s:%s" .Values.image.repository $tag }}
{{- end }}
{{- end }}

{{/*
Name of the Secret holding SQL_DSN / REDIS_CONN_STRING / SESSION_SECRET.
*/}}
{{- define "new-api.secretName" -}}
{{- if .Values.auth.existingSecret -}}
{{ .Values.auth.existingSecret }}
{{- else -}}
{{ include "new-api.fullname" . }}
{{- end -}}
{{- end }}

{{/*
Build SQL_DSN. Credentials are URL-encoded so passwords containing
@, :, /, ? etc. do not break URI parsing (upstream exits on a bad DSN).
PostgreSQL: postgresql://user:pass@host:port/db
MySQL:      user:pass@tcp(host:port)/db  (Go MySQL driver format)
*/}}
{{- define "new-api.databaseDSN" -}}
{{- $user := urlquery .Values.database.username -}}
{{- $pass := urlquery .Values.auth.databasePassword -}}
{{- if eq .Values.database.type "postgresql" }}
{{- printf "postgresql://%s:%s@%s:%v/%s" $user $pass .Values.database.host .Values.database.port .Values.database.name }}
{{- else if eq .Values.database.type "mysql" }}
{{- printf "%s:%s@tcp(%s:%v)/%s" $user $pass .Values.database.host .Values.database.port .Values.database.name }}
{{- end }}
{{- end }}

{{/*
Build REDIS_CONN_STRING, rendered only when redis.host is set.
Upstream treats an empty variable as "Redis disabled" but a non-empty
unreachable one as a fatal startup error.
*/}}
{{- define "new-api.redisConnString" -}}
{{- if .Values.auth.redisPassword }}
{{- printf "redis://:%s@%s:%v/%v" (urlquery .Values.auth.redisPassword) .Values.redis.host .Values.redis.port .Values.redis.db }}
{{- else }}
{{- printf "redis://%s:%v/%v" .Values.redis.host .Values.redis.port .Values.redis.db }}
{{- end }}
{{- end }}

{{/*
Placeholder values that must never reach a running release.
*/}}
{{- define "new-api.hasPlaceholder" -}}
{{- $v := . | lower | trim -}}
{{- if or (hasPrefix "random_string" $v) (hasPrefix "change" $v) (hasPrefix "replace" $v) (hasPrefix "your-" $v) (eq $v "placeholder") }}true{{ end }}
{{- end }}

{{/*
Render-time validation gate, invoked from templates/validate.yaml.
Emits nothing; calls fail with an aggregated list of problems.
*/}}
{{- define "new-api.validateValues" -}}
{{- $problems := list -}}
{{- $minReplicas := .Values.replicaCount -}}
{{- if .Values.autoscaling.enabled -}}
{{- $minReplicas = .Values.autoscaling.minReplicas -}}
{{- end -}}

{{- if not (has (printf "%s" .Values.database.type) (list "" "postgresql" "mysql")) -}}
{{- $problems = concat $problems (list (printf "database.type must be one of \"postgresql\", \"mysql\" or \"\" (SQLite), got %q" .Values.database.type)) -}}
{{- end -}}

{{- if .Values.database.host -}}
{{- if eq (printf "%s" .Values.database.type) "" -}}
{{- $problems = concat $problems (list "database.host is set but database.type is empty; choose postgresql or mysql") -}}
{{- end -}}
{{- if not .Values.database.username -}}
{{- $problems = concat $problems (list "database.username is required when database.host is set") -}}
{{- end -}}
{{- if not .Values.auth.existingSecret -}}
{{- if not .Values.auth.databasePassword -}}
{{- $problems = concat $problems (list "auth.databasePassword is required for an external database (or set auth.existingSecret)") -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- if or (lt (int .Values.redis.db) 0) (gt (int .Values.redis.db) 15) -}}
{{- $problems = concat $problems (list (printf "redis.db must be between 0 and 15, got %v" .Values.redis.db)) -}}
{{- end -}}

{{- if not (has (printf "%s" .Values.logsVolume.type) (list "pvc" "emptyDir" "hostPath")) -}}
{{- $problems = concat $problems (list (printf "logsVolume.type must be pvc, emptyDir or hostPath, got %q" .Values.logsVolume.type)) -}}
{{- end -}}

{{- if and .Values.nodeType (not (has .Values.nodeType (list "master" "slave"))) -}}
{{- $problems = concat $problems (list (printf "nodeType must be \"master\", \"slave\" or empty, got %q" .Values.nodeType)) -}}
{{- end -}}

{{- range $key := list "sessionSecret" "cryptoSecret" -}}
{{- $val := index $.Values.auth $key -}}
{{- if and $val (eq (include "new-api.hasPlaceholder" $val) "true") -}}
{{- $problems = concat $problems (list (printf "auth.%s still contains a placeholder value; generate a real one with: openssl rand -hex 32" $key)) -}}
{{- end -}}
{{- end -}}
{{- if gt (int $minReplicas) 1 -}}
{{- if not .Values.database.host -}}
{{- $problems = concat $problems (list "more than one replica requires an external database: SQLite lives on each pod's own volume and replicas would not share data") -}}
{{- end -}}
{{- if and (not .Values.auth.sessionSecret) (not .Values.auth.existingSecret) -}}
{{- $problems = concat $problems (list "more than one replica requires auth.sessionSecret (openssl rand -hex 32) or auth.existingSecret; otherwise each pod generates a random session secret") -}}
{{- end -}}
{{- end -}}

{{- if and .Values.podDisruptionBudget.enabled .Values.podDisruptionBudget.minAvailable (ge (int .Values.podDisruptionBudget.minAvailable) (int $minReplicas)) -}}
{{- $problems = concat $problems (list (printf "podDisruptionBudget.minAvailable (%v) >= minimum replica count (%v) blocks every voluntary disruption; use maxUnavailable instead" .Values.podDisruptionBudget.minAvailable $minReplicas)) -}}
{{- end -}}

{{- if .Values.autoscaling.enabled -}}
{{- if gt (int .Values.autoscaling.minReplicas) (int .Values.autoscaling.maxReplicas) -}}
{{- $problems = concat $problems (list "autoscaling.minReplicas must be <= autoscaling.maxReplicas") -}}
{{- end -}}
{{- end -}}

{{- if $problems -}}
{{- fail (printf "new-api chart value validation failed:\n  - %s" (join "\n  - " $problems)) -}}
{{- end -}}
{{- end -}}
