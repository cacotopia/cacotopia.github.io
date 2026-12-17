{{- define "oac.name" -}}
{{- default .Chart.Name .Values.nameOverride | toString | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "oac.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | toString | trimSuffix "-" -}}
{{- else -}}
{{- $name := include "oac.name" . -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "oac.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "oac.selectorLabels" -}}
app.kubernetes.io/name: {{ include "oac.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "oac.labels" -}}
helm.sh/chart: {{ include "oac.chart" . }}
{{ include "oac.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "oac.image" -}}
{{- $image := index .root.Values.images .component -}}
{{- printf "%s:%s" $image.repository ($image.tag | default .root.Chart.AppVersion) -}}
{{- end -}}

{{- define "oac.imagePullSecrets" -}}
{{- with .Values.imagePullSecrets -}}
imagePullSecrets:
  {{- toYaml . | nindent 2 }}
{{- end -}}
{{- end -}}

{{- define "oac.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (printf "%s-sa" (include "oac.fullname" .)) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{- define "oac.secretName" -}}
{{- default (printf "%s-secret" (include "oac.fullname" .)) .Values.secrets.existingSecret -}}
{{- end -}}

{{- define "oac.dataClaimName" -}}
{{- if .Values.persistence.data.existingClaim -}}
{{- .Values.persistence.data.existingClaim -}}
{{- else -}}
{{- printf "%s-data" (include "oac.fullname" .) -}}
{{- end -}}
{{- end -}}

{{- define "oac.postgresqlHost" -}}
{{- if .Values.postgresql.host -}}
{{- .Values.postgresql.host -}}
{{- else -}}
{{- $chartName := default "postgresql" .Values.postgresql.nameOverride -}}
{{- $fullname := .Values.postgresql.fullnameOverride | default (ternary .Release.Name (printf "%s-%s" .Release.Name $chartName) (contains $chartName .Release.Name)) -}}
{{- $fullname | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "oac.redisHost" -}}
{{- if .Values.redis.host -}}
{{- .Values.redis.host -}}
{{- else -}}
{{- $chartName := default "redis" .Values.redis.nameOverride -}}
{{- $fullname := .Values.redis.fullnameOverride | default (ternary .Release.Name (printf "%s-%s" .Release.Name $chartName) (contains $chartName .Release.Name)) -}}
{{- printf "%s-master" $fullname | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "oac.urlquery" -}}
{{- urlquery (toString .) | replace "+" "%20" -}}
{{- end -}}

{{- define "oac.databaseUrl" -}}
{{- if .Values.postgresql.enabled -}}
{{- $auth := .Values.postgresql.auth -}}
{{- $port := dig "primary" "service" "ports" "postgresql" 5432 .Values.postgresql -}}
{{- printf "postgresql://%s:%s@%s:%v/%s?sslmode=disable" (include "oac.urlquery" $auth.username) (include "oac.urlquery" $auth.password) (include "oac.postgresqlHost" .) $port (include "oac.urlquery" $auth.database) -}}
{{- else -}}
{{- .Values.secrets.databaseUrl -}}
{{- end -}}
{{- end -}}

{{- define "oac.redisUrl" -}}
{{- if .Values.redis.enabled -}}
{{- $auth := .Values.redis.auth -}}
{{- $port := dig "master" "service" "ports" "redis" 6379 .Values.redis -}}
{{- printf "redis://:%s@%s:%v/0" (include "oac.urlquery" $auth.password) (include "oac.redisHost" .) $port -}}
{{- else -}}
{{- .Values.secrets.redisUrl -}}
{{- end -}}
{{- end -}}

{{- define "oac.agentConfigured" -}}
{{- if or .Values.agent.enabled .Values.agent.externalURL -}}true{{- end -}}
{{- end -}}

{{- define "oac.agentUrl" -}}
{{- if .Values.agent.enabled -}}
{{- printf "http://%s-agent:8081" (include "oac.fullname" .) -}}
{{- else -}}
{{- .Values.agent.externalURL -}}
{{- end -}}
{{- end -}}

{{- define "oac.databaseEnv" -}}
- name: DATABASE_URL
  valueFrom:
    secretKeyRef:
      name: {{ include "oac.secretName" . }}
      key: DATABASE_URL
{{- end -}}

{{- define "oac.redisEnv" -}}
- name: REDIS_URL
  valueFrom:
    secretKeyRef:
      name: {{ include "oac.secretName" . }}
      key: REDIS_URL
{{- end -}}

{{- define "oac.agentTokenEnv" -}}
- name: YINGCE_AGENT_TOKEN
  valueFrom:
    secretKeyRef:
      name: {{ include "oac.secretName" . }}
      key: YINGCE_AGENT_TOKEN
{{- end -}}

{{- define "oac.scheduling" -}}
{{- with .Values.nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.tolerations }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.affinity }}
affinity:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "oac.podSecurityContext" -}}
runAsNonRoot: true
runAsUser: 1000
runAsGroup: 1000
fsGroup: 1000
seccompProfile:
  type: RuntimeDefault
{{- end -}}

{{- define "oac.containerSecurityContext" -}}
allowPrivilegeEscalation: false
capabilities:
  drop:
    - ALL
{{- end -}}

{{- define "oac.isInteger" -}}
{{- if or (kindIs "int" .) (kindIs "int64" .) (and (kindIs "float64" .) (eq . (float64 (int .)))) -}}true{{- end -}}
{{- end -}}

{{- define "oac.hasPlaceholder" -}}
{{- if and (kindIs "string" .) (or (contains "REPLACE_ME" .) (contains "CHANGE-ME" .)) -}}true{{- end -}}
{{- end -}}

{{- define "oac.validateValues" -}}
{{- $problems := list -}}
{{- $fullname := include "oac.fullname" . -}}
{{- if gt (len $fullname) 40 -}}
{{- $problems = concat $problems (list "rendered fullname must be <= 40 characters") -}}
{{- end -}}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" $fullname) -}}
{{- $problems = concat $problems (list "nameOverride/fullnameOverride/release name must produce an RFC 1123 label (lowercase alphanumeric or '-', beginning and ending with alphanumeric)") -}}
{{- end -}}

{{- if not (include "oac.isInteger" .Values.backend.replicaCount) -}}
{{- $problems = concat $problems (list "backend.replicaCount must be an integer and must be exactly 1") -}}
{{- else if ne (int .Values.backend.replicaCount) 1 -}}
{{- $problems = concat $problems (list "backend.replicaCount must be exactly 1: /data is local and the remote agent bridge is Pod-specific") -}}
{{- end -}}
{{- if not (include "oac.isInteger" .Values.web.replicaCount) -}}
{{- $problems = concat $problems (list "web.replicaCount must be a positive integer") -}}
{{- else if lt (int .Values.web.replicaCount) 1 -}}
{{- $problems = concat $problems (list "web.replicaCount must be at least 1") -}}
{{- end -}}
{{- if .Values.agent.enabled -}}
{{- if not (include "oac.isInteger" .Values.agent.replicaCount) -}}
{{- $problems = concat $problems (list "agent.replicaCount must be an integer and must be exactly 1 when agent.enabled=true") -}}
{{- else if ne (int .Values.agent.replicaCount) 1 -}}
{{- $problems = concat $problems (list "agent.replicaCount must be exactly 1 when agent.enabled=true") -}}
{{- end -}}
{{- end -}}

{{- $service := .Values.web.service | default dict -}}
{{- $serviceType := get $service "type" -}}
{{- if not (has $serviceType (list "ClusterIP" "NodePort" "LoadBalancer")) -}}
{{- $problems = concat $problems (list (printf "web.service.type %v is invalid; use ClusterIP, NodePort or LoadBalancer" $serviceType)) -}}
{{- end -}}
{{- if hasKey $service "nodePort" -}}
{{- $nodePort := index $service "nodePort" -}}
{{- if not (kindIs "invalid" $nodePort) -}}
{{- if not (include "oac.isInteger" $nodePort) -}}
{{- $problems = concat $problems (list "web.service.nodePort must be null or an integer from 30000 to 32767") -}}
{{- else if or (lt (int $nodePort) 30000) (gt (int $nodePort) 32767) -}}
{{- $problems = concat $problems (list "web.service.nodePort must be between 30000 and 32767") -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- $ingress := .Values.ingress | default dict -}}
{{- if get $ingress "enabled" -}}
{{- $hosts := get $ingress "hosts" -}}
{{- if not (kindIs "slice" $hosts) -}}
{{- $problems = concat $problems (list "ingress.hosts must be a list of non-empty hostnames when ingress.enabled=true") -}}
{{- else if eq (len $hosts) 0 -}}
{{- $problems = concat $problems (list "ingress.enabled=true but ingress.hosts is empty; set at least one hostname") -}}
{{- else -}}
{{- range $host := $hosts -}}
{{- if not (and (kindIs "string" $host) (trim $host)) -}}
{{- $problems = concat $problems (list "every ingress.hosts entry must be a non-empty hostname string") -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- $data := .Values.persistence.data | default dict -}}
{{- $accessMode := get $data "accessMode" -}}
{{- if not (and (kindIs "string" $accessMode) (trim $accessMode)) -}}
{{- $problems = concat $problems (list "persistence.data.accessMode must be non-empty") -}}
{{- else if eq $accessMode "ReadOnlyMany" -}}
{{- $problems = concat $problems (list "persistence.data.accessMode cannot be ReadOnlyMany because backend writes to /data") -}}
{{- end -}}

{{- $secrets := .Values.secrets | default dict -}}
{{- $existing := get $secrets "existingSecret" | default "" -}}
{{- $databaseURL := get $secrets "databaseUrl" | default "" -}}
{{- $redisURL := get $secrets "redisUrl" | default "" -}}
{{- $agentToken := get $secrets "agentToken" | default "" -}}
{{- if $existing -}}
{{- if or $databaseURL $redisURL $agentToken -}}
{{- $problems = concat $problems (list "secrets.existingSecret and direct secrets.databaseUrl/redisUrl/agentToken are mutually exclusive; put values only in the external Secret") -}}
{{- end -}}
{{- else -}}
{{- if .Values.postgresql.enabled -}}
{{- $password := .Values.postgresql.auth.password | default "" -}}
{{- if not $password -}}
{{- $problems = concat $problems (list "postgresql.auth.password is required when the bundled PostgreSQL is enabled") -}}
{{- else if include "oac.hasPlaceholder" $password -}}
{{- $problems = concat $problems (list "postgresql.auth.password contains REPLACE_ME/CHANGE-ME; generate a real password") -}}
{{- end -}}
{{- if $databaseURL -}}
{{- $problems = concat $problems (list "secrets.databaseUrl must be empty while postgresql.enabled=true; configure postgresql.auth instead") -}}
{{- end -}}
{{- else -}}
{{- if not $databaseURL -}}
{{- $problems = concat $problems (list "secrets.databaseUrl is required when postgresql.enabled=false and secrets.existingSecret is empty") -}}
{{- else if not (kindIs "string" $databaseURL) -}}
{{- $problems = concat $problems (list "secrets.databaseUrl must be a connection-string string") -}}
{{- else if not (or (hasPrefix "postgres://" $databaseURL) (hasPrefix "postgresql://" $databaseURL)) -}}
{{- $problems = concat $problems (list "secrets.databaseUrl must start with postgres:// or postgresql://") -}}
{{- else if include "oac.hasPlaceholder" $databaseURL -}}
{{- $problems = concat $problems (list "secrets.databaseUrl contains REPLACE_ME/CHANGE-ME; replace it with real connection details") -}}
{{- end -}}
{{- end -}}

{{- if .Values.redis.enabled -}}
{{- $password := .Values.redis.auth.password | default "" -}}
{{- if not $password -}}
{{- $problems = concat $problems (list "redis.auth.password is required when bundled Redis is enabled") -}}
{{- else if include "oac.hasPlaceholder" $password -}}
{{- $problems = concat $problems (list "redis.auth.password contains REPLACE_ME/CHANGE-ME; generate a real password") -}}
{{- end -}}
{{- if $redisURL -}}
{{- $problems = concat $problems (list "secrets.redisUrl must be empty while redis.enabled=true; configure redis.auth instead") -}}
{{- end -}}
{{- else -}}
{{- if not $redisURL -}}
{{- $problems = concat $problems (list "secrets.redisUrl is required when redis.enabled=false and secrets.existingSecret is empty") -}}
{{- else if not (kindIs "string" $redisURL) -}}
{{- $problems = concat $problems (list "secrets.redisUrl must be a connection-string string") -}}
{{- else if not (or (hasPrefix "redis://" $redisURL) (hasPrefix "rediss://" $redisURL)) -}}
{{- $problems = concat $problems (list "secrets.redisUrl must start with redis:// or rediss://") -}}
{{- else if include "oac.hasPlaceholder" $redisURL -}}
{{- $problems = concat $problems (list "secrets.redisUrl contains REPLACE_ME/CHANGE-ME; replace it with real connection details") -}}
{{- end -}}
{{- end -}}

{{- if include "oac.agentConfigured" . -}}
{{- if not $agentToken -}}
{{- $problems = concat $problems (list "secrets.agentToken is required when agent.enabled=true or agent.externalURL is set (openssl rand -hex 32)") -}}
{{- else if not (kindIs "string" $agentToken) -}}
{{- $problems = concat $problems (list "secrets.agentToken must be a string containing at least 32 characters") -}}
{{- else if lt (len $agentToken) 32 -}}
{{- $problems = concat $problems (list "secrets.agentToken must contain at least 32 characters; openssl rand -hex 32 produces 64") -}}
{{- else if include "oac.hasPlaceholder" $agentToken -}}
{{- $problems = concat $problems (list "secrets.agentToken contains REPLACE_ME/CHANGE-ME; generate a real token") -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- if and .Values.agent.enabled .Values.agent.externalURL -}}
{{- $problems = concat $problems (list "agent.externalURL must be empty when agent.enabled=true; the chart creates the in-cluster agent Service") -}}
{{- end -}}

{{- if $problems -}}
{{- fail (printf "open-ai-canvas values validation failed:\n- %s" (join "\n- " $problems)) -}}
{{- end -}}
{{- end -}}
