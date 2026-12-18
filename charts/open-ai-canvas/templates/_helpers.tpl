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

{{- define "oac.subchartFullname" -}}
{{- $values := .values -}}
{{- $fullnameOverride := get $values "fullnameOverride" -}}
{{- if and (kindIs "string" $fullnameOverride) $fullnameOverride -}}
{{- $fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $chartName := .chartName -}}
{{- $nameOverride := get $values "nameOverride" -}}
{{- if and (kindIs "string" $nameOverride) $nameOverride -}}{{- $chartName = $nameOverride -}}{{- end -}}
{{- if contains $chartName .releaseName -}}
{{- .releaseName | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .releaseName $chartName | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "oac.postgresqlFullname" -}}
{{- $values := get .Values "postgresql" -}}
{{- if not (kindIs "map" $values) -}}{{- $values = dict -}}{{- end -}}
{{- include "oac.subchartFullname" (dict "values" $values "releaseName" .Release.Name "chartName" "postgresql") -}}
{{- end -}}

{{- define "oac.redisFullname" -}}
{{- $values := get .Values "redis" -}}
{{- if not (kindIs "map" $values) -}}{{- $values = dict -}}{{- end -}}
{{- include "oac.subchartFullname" (dict "values" $values "releaseName" .Release.Name "chartName" "redis") -}}
{{- end -}}

{{- define "oac.postgresqlHost" -}}
{{- $values := get .Values "postgresql" -}}
{{- $host := "" -}}
{{- if kindIs "map" $values -}}{{- $host = get $values "host" -}}{{- end -}}
{{- if and (kindIs "string" $host) $host -}}
{{- $host -}}
{{- else -}}
{{- include "oac.postgresqlFullname" . -}}
{{- end -}}
{{- end -}}

{{- define "oac.redisHost" -}}
{{- $values := get .Values "redis" -}}
{{- $host := "" -}}
{{- if kindIs "map" $values -}}{{- $host = get $values "host" -}}{{- end -}}
{{- if and (kindIs "string" $host) $host -}}
{{- $host -}}
{{- else -}}
{{- printf "%s-master" (include "oac.redisFullname" .) -}}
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
{{- if kindIs "map" .Values.agent -}}
{{- if or .Values.agent.enabled (.Values.agent.externalURL | default "") -}}true{{- end -}}
{{- end -}}
{{- end -}}

{{- define "oac.agentUrl" -}}
{{- if and (kindIs "map" .Values.agent) .Values.agent.enabled -}}
{{- printf "http://%s-agent:8081" (include "oac.fullname" .) -}}
{{- else if kindIs "map" .Values.agent -}}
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

{{- define "oac.migrationJobName" -}}
{{- $seed := dict
  "releaseRevision" .Release.Revision
  "chartVersion" .Chart.Version
  "backendImage" (include "oac.image" (dict "root" . "component" "backend"))
  "imagePullPolicy" .Values.images.pullPolicy
  "migrate" .Values.migrate
  "serviceAccountName" (include "oac.serviceAccountName" .)
  "imagePullSecrets" .Values.imagePullSecrets
  "nodeSelector" .Values.nodeSelector
  "tolerations" .Values.tolerations
  "affinity" .Values.affinity
  "databaseEnv" (include "oac.databaseEnv" .)
-}}
{{- $hash := toYaml $seed | sha256sum | trunc 10 -}}
{{- printf "%s-migrate-%s" (include "oac.fullname" .) $hash -}}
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

{{- define "oac.agentRangeError" -}}
{{- if not (include "oac.isInteger" .value) -}}
agent.{{ .field }} must be an integer when agent.enabled=true
{{- else if or (lt (int .value) .min) (gt (int .value) .max) -}}
agent.{{ .field }} must be between {{ .min }} and {{ .max }} when agent.enabled=true
{{- end -}}
{{- end -}}

{{- define "oac.hasPlaceholder" -}}
{{- if and (kindIs "string" .) (or (contains "REPLACE_ME" .) (contains "CHANGE-ME" .)) -}}true{{- end -}}
{{- end -}}

{{- define "oac.validDNSLabel" -}}
{{- if and (kindIs "string" .) (le (len .) 63) (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" .) -}}true{{- end -}}
{{- end -}}

{{- define "oac.validDNSSubdomain" -}}
{{- if and (kindIs "string" .) (le (len .) 253) -}}
{{- $valid := true -}}
{{- range $label := splitList "." . -}}
{{- if not (include "oac.validDNSLabel" $label) -}}{{- $valid = false -}}{{- end -}}
{{- end -}}
{{- if $valid -}}true{{- end -}}
{{- end -}}
{{- end -}}

{{- define "oac.validIngressHost" -}}
{{- if and (kindIs "string" .) (le (len .) 253) -}}
{{- $hostname := . -}}
{{- if hasPrefix "*." . -}}{{- $hostname = trimPrefix "*." . -}}{{- end -}}
{{- if include "oac.validDNSSubdomain" $hostname -}}true{{- end -}}
{{- end -}}
{{- end -}}

{{- define "oac.validateValues" -}}
{{- $problems := list -}}
{{- $labelPattern := "^[A-Za-z0-9]([-A-Za-z0-9_.]*[A-Za-z0-9])?$" -}}
{{- $urlAuthorityPattern := "([^/?#]*@)?(\\[[^]]+\\]|[^/?#:@]+)[^/?#]*(/|\\?|#|$)" -}}
{{- $global := .Values.global -}}
{{- if not (kindIs "map" $global) -}}
{{- $global = dict -}}
{{- end -}}
{{- $globalPostgresql := get $global "postgresql" -}}
{{- if not (kindIs "map" $globalPostgresql) -}}
{{- $globalPostgresql = dict -}}
{{- end -}}
{{- $globalPostgresqlAuth := get $globalPostgresql "auth" -}}
{{- if not (kindIs "map" $globalPostgresqlAuth) -}}
{{- $globalPostgresqlAuth = dict -}}
{{- end -}}
{{- $globalPostgresqlService := get $globalPostgresql "service" -}}
{{- if not (kindIs "map" $globalPostgresqlService) -}}
{{- $globalPostgresqlService = dict -}}
{{- end -}}
{{- $globalPostgresqlServicePorts := get $globalPostgresqlService "ports" -}}
{{- if not (kindIs "map" $globalPostgresqlServicePorts) -}}
{{- $globalPostgresqlServicePorts = dict -}}
{{- end -}}
{{- $globalRedis := get $global "redis" -}}
{{- if not (kindIs "map" $globalRedis) -}}
{{- $globalRedis = dict -}}
{{- end -}}
{{- $fullname := include "oac.fullname" . -}}
{{- $name := include "oac.name" . -}}
{{- if or (not $name) (gt (len $name) 63) (not (regexMatch $labelPattern $name)) -}}
{{- $problems = concat $problems (list "oac.name must be a non-empty Kubernetes label value of at most 63 characters, beginning and ending with an alphanumeric character and containing only alphanumeric characters, '-', '_' or '.'") -}}
{{- end -}}
{{- if or (not .Release.Name) (gt (len .Release.Name) 63) (not (regexMatch $labelPattern .Release.Name)) -}}
{{- $problems = concat $problems (list "release name must be a valid app.kubernetes.io/instance label value of at most 63 characters") -}}
{{- end -}}
{{- if gt (len $fullname) 40 -}}
{{- $problems = concat $problems (list "rendered fullname must be <= 40 characters") -}}
{{- end -}}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" $fullname) -}}
{{- $problems = concat $problems (list "nameOverride/fullnameOverride/release name must produce an RFC 1123 label (lowercase alphanumeric or '-', beginning and ending with alphanumeric)") -}}
{{- end -}}

{{- $backend := .Values.backend -}}
{{- if not (kindIs "map" $backend) -}}
{{- $problems = concat $problems (list "backend must be a map") -}}
{{- else if not (include "oac.isInteger" (get $backend "replicaCount")) -}}
{{- $problems = concat $problems (list "backend.replicaCount must be an integer and must be exactly 1") -}}
{{- else if ne (int (get $backend "replicaCount")) 1 -}}
{{- $problems = concat $problems (list "backend.replicaCount must be exactly 1: /data is local and the remote agent bridge is Pod-specific") -}}
{{- end -}}
{{- if kindIs "map" $backend -}}
{{- $backendExtraEnv := get $backend "extraEnv" -}}
{{- if not (kindIs "slice" $backendExtraEnv) -}}
{{- $problems = concat $problems (list "backend.extraEnv must be a list") -}}
{{- else -}}
{{- range $envIndex, $envEntry := $backendExtraEnv -}}
{{- if kindIs "map" $envEntry -}}
{{- $envName := get $envEntry "name" -}}
{{- if and (kindIs "string" $envName) (or (eq $envName "DATABASE_URL") (eq $envName "CANVAS_DATABASE_DRIVER")) -}}
{{- $problems = concat $problems (list (printf "backend.extraEnv[%d] sets unsupported managed variable %q; DATABASE_URL and CANVAS_DATABASE_DRIVER cannot be overridden because migration, database waiting, and migration verification must all use the same PostgreSQL target; remove the override and configure the target through secrets.databaseUrl, secrets.existingSecret, or bundled postgresql.* values" $envIndex $envName)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- $web := .Values.web -}}
{{- if not (kindIs "map" $web) -}}
{{- $problems = concat $problems (list "web must be a map") -}}
{{- else -}}
{{- $webReplicaCount := get $web "replicaCount" -}}
{{- if not (include "oac.isInteger" $webReplicaCount) -}}
{{- $problems = concat $problems (list "web.replicaCount must be a positive integer") -}}
{{- else if lt (int $webReplicaCount) 1 -}}
{{- $problems = concat $problems (list "web.replicaCount must be at least 1") -}}
{{- end -}}
{{- $service := get $web "service" -}}
{{- if not (kindIs "map" $service) -}}
{{- $problems = concat $problems (list "web.service must be a map") -}}
{{- else -}}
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
{{- end -}}
{{- end -}}

{{- $agent := .Values.agent -}}
{{- $agentValid := kindIs "map" $agent -}}
{{- $agentEnabled := false -}}
{{- $agentExternalURL := "" -}}
{{- if not $agentValid -}}
{{- $problems = concat $problems (list "agent must be a map") -}}
{{- else -}}
{{- $agentEnabledValue := get $agent "enabled" -}}
{{- if not (kindIs "bool" $agentEnabledValue) -}}
{{- $problems = concat $problems (list "agent.enabled must be a boolean") -}}
{{- else -}}
{{- $agentEnabled = $agentEnabledValue -}}
{{- end -}}
{{- $agentExternalURL = get $agent "externalURL" | default "" -}}
{{- if $agentEnabled -}}
{{- $agentReplicaCount := get $agent "replicaCount" -}}
{{- if not (include "oac.isInteger" $agentReplicaCount) -}}
{{- $problems = concat $problems (list "agent.replicaCount must be an integer and must be exactly 1 when agent.enabled=true") -}}
{{- else if ne (int $agentReplicaCount) 1 -}}
{{- $problems = concat $problems (list "agent.replicaCount must be exactly 1 when agent.enabled=true") -}}
{{- end -}}
{{- $agentRangeRules := list
  (dict "field" "maxSessions" "value" (get $agent "maxSessions") "min" 1 "max" 64)
  (dict "field" "sessionCap" "value" (get $agent "sessionCap") "min" 1 "max" 64)
  (dict "field" "nodeMemoryMB" "value" (get $agent "nodeMemoryMB") "min" 1 "max" 8192)
  (dict "field" "maxQueue" "value" (get $agent "maxQueue") "min" 1 "max" 1024)
  (dict "field" "queueTimeoutSeconds" "value" (get $agent "queueTimeoutSeconds") "min" 1 "max" 600)
  (dict "field" "bodyTimeoutSeconds" "value" (get $agent "bodyTimeoutSeconds") "min" 1 "max" 300)
  (dict "field" "killGraceSeconds" "value" (get $agent "killGraceSeconds") "min" 1 "max" 60)
  (dict "field" "orphanTTLSeconds" "value" (get $agent "orphanTTLSeconds") "min" 1 "max" 604800)
-}}
{{- range $rule := $agentRangeRules -}}
{{- $rangeError := include "oac.agentRangeError" $rule -}}
{{- if $rangeError -}}
{{- $problems = concat $problems (list $rangeError) -}}
{{- end -}}
{{- end -}}
{{- $agentTmpfs := get $agent "tmpfs" -}}
{{- if not (kindIs "map" $agentTmpfs) -}}
{{- $problems = concat $problems (list "agent.tmpfs must be a map when agent.enabled=true") -}}
{{- else -}}
{{- $sizeLimit := get $agentTmpfs "sizeLimit" -}}
{{- $sizeLimitText := "" -}}
{{- if not (kindIs "invalid" $sizeLimit) -}}
{{- $sizeLimitText = toString $sizeLimit -}}
{{- end -}}
{{- $quantityPattern := "^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9]+|Ki|Mi|Gi|Ti|Pi|Ei|[numkKMGTPE])?$" -}}
{{- if or (eq (trim $sizeLimitText) "") (not (regexMatch $quantityPattern $sizeLimitText)) -}}
{{- $problems = concat $problems (list "agent.tmpfs.sizeLimit must be a non-empty valid Kubernetes quantity when agent.enabled=true") -}}
{{- end -}}
{{- end -}}
{{- if not (kindIs "slice" (get $agent "extraEnv")) -}}
{{- $problems = concat $problems (list "agent.extraEnv must be a list when agent.enabled=true") -}}
{{- end -}}
{{- end -}}
{{- if and $agentEnabled $agentExternalURL -}}
{{- $problems = concat $problems (list "agent.externalURL must be empty when agent.enabled=true; the chart creates the in-cluster agent Service") -}}
{{- else if and (not $agentEnabled) $agentExternalURL -}}
{{- if not (and (kindIs "string" $agentExternalURL) (regexMatch (printf "^https?://%s" $urlAuthorityPattern) $agentExternalURL)) -}}
{{- $problems = concat $problems (list "agent.externalURL must be an absolute http:// or https:// URL with a non-empty host when agent.enabled=false") -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $agentConfigured := or $agentEnabled $agentExternalURL -}}

{{- $ingress := .Values.ingress -}}
{{- if not (kindIs "map" $ingress) -}}
{{- $problems = concat $problems (list "ingress must be a map") -}}
{{- else -}}
{{- $ingressEnabled := get $ingress "enabled" -}}
{{- if not (kindIs "bool" $ingressEnabled) -}}
{{- $problems = concat $problems (list "ingress.enabled must be a boolean") -}}
{{- else if $ingressEnabled -}}
{{- if hasKey $ingress "className" -}}
{{- $className := index $ingress "className" -}}
{{- if and (not (kindIs "invalid" $className)) (not (kindIs "string" $className)) -}}
{{- $problems = concat $problems (list "ingress.className must be a string or null when ingress.enabled=true; an empty string or null omits ingressClassName") -}}
{{- end -}}
{{- end -}}
{{- if hasKey $ingress "annotations" -}}
{{- $annotations := index $ingress "annotations" -}}
{{- if not (kindIs "invalid" $annotations) -}}
{{- if not (kindIs "map" $annotations) -}}
{{- $problems = concat $problems (list "ingress.annotations must be a map or null when present and ingress.enabled=true") -}}
{{- else -}}
{{- range $annotationKey, $annotationValue := $annotations -}}
{{- if not (kindIs "string" $annotationKey) -}}
{{- $problems = concat $problems (list (printf "every ingress.annotations key must be a string; got %v" $annotationKey)) -}}
{{- else if not (kindIs "string" $annotationValue) -}}
{{- $problems = concat $problems (list (printf "ingress.annotations[%q] must have a string value; quote numeric, boolean, or null annotation values" $annotationKey)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if hasKey $ingress "tls" -}}
{{- $tls := index $ingress "tls" -}}
{{- if not (kindIs "invalid" $tls) -}}
{{- if not (kindIs "slice" $tls) -}}
{{- $problems = concat $problems (list "ingress.tls must be a list or null when present and ingress.enabled=true") -}}
{{- else -}}
{{- range $tlsIndex, $tlsItem := $tls -}}
{{- if not (kindIs "map" $tlsItem) -}}
{{- $problems = concat $problems (list (printf "ingress.tls[%d] must be a map with optional string secretName and optional hosts list" $tlsIndex)) -}}
{{- else -}}
{{- if hasKey $tlsItem "secretName" -}}
{{- $secretName := index $tlsItem "secretName" -}}
{{- if not (kindIs "string" $secretName) -}}
{{- $problems = concat $problems (list (printf "ingress.tls[%d].secretName must be a string when present; omit the key for no secret" $tlsIndex)) -}}
{{- end -}}
{{- end -}}
{{- if hasKey $tlsItem "hosts" -}}
{{- $tlsHosts := index $tlsItem "hosts" -}}
{{- if not (kindIs "slice" $tlsHosts) -}}
{{- $problems = concat $problems (list (printf "ingress.tls[%d].hosts must be a list of valid hostname strings when present; omit the key for no hosts" $tlsIndex)) -}}
{{- else -}}
{{- range $hostIndex, $host := $tlsHosts -}}
{{- if not (include "oac.validIngressHost" $host) -}}
{{- $problems = concat $problems (list (printf "every ingress.tls hosts entry must be a valid non-empty hostname string; ingress.tls[%d].hosts[%d]=%v must be at most 253 characters, use lowercase DNS labels of at most 63 characters without leading/trailing hyphens, and may have at most one leading *. wildcard label; schemes, ports, paths, whitespace, uppercase, underscores, and bare * are invalid" $tlsIndex $hostIndex $host)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $hosts := get $ingress "hosts" -}}
{{- if not (kindIs "slice" $hosts) -}}
{{- $problems = concat $problems (list "ingress.hosts must be a list of non-empty hostnames when ingress.enabled=true") -}}
{{- else if eq (len $hosts) 0 -}}
{{- $problems = concat $problems (list "ingress.enabled=true but ingress.hosts is empty; set at least one hostname") -}}
{{- else -}}
{{- range $hostIndex, $host := $hosts -}}
{{- if not (include "oac.validIngressHost" $host) -}}
{{- $problems = concat $problems (list (printf "every ingress.hosts entry must be a non-empty hostname string; ingress.hosts[%d]=%v must be at most 253 characters, use lowercase DNS labels of at most 63 characters without leading/trailing hyphens, and may have at most one leading *. wildcard label; schemes, ports, paths, whitespace, uppercase, underscores, and bare * are invalid" $hostIndex $host)) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- $persistence := .Values.persistence -}}
{{- if not (kindIs "map" $persistence) -}}
{{- $problems = concat $problems (list "persistence must be a map") -}}
{{- else -}}
{{- $data := get $persistence "data" -}}
{{- if not (kindIs "map" $data) -}}
{{- $problems = concat $problems (list "persistence.data must be a map") -}}
{{- else -}}
{{- $accessMode := get $data "accessMode" -}}
{{- if not (and (kindIs "string" $accessMode) (trim $accessMode)) -}}
{{- $problems = concat $problems (list "persistence.data.accessMode must be non-empty") -}}
{{- else if and (eq $accessMode "ReadOnlyMany") (get $data "enabled") (not (get $data "existingClaim")) -}}
{{- $problems = concat $problems (list "persistence.data.accessMode cannot be ReadOnlyMany when this chart creates the data PVC because backend writes to /data; disable persistence.data or set existingClaim to use an existing claim") -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- $migrate := .Values.migrate -}}
{{- if not (kindIs "map" $migrate) -}}
{{- $problems = concat $problems (list "migrate must be a map") -}}
{{- else -}}
{{- $backoffLimit := get $migrate "backoffLimit" -}}
{{- if not (include "oac.isInteger" $backoffLimit) -}}
{{- $problems = concat $problems (list "migrate.backoffLimit must be an integer greater than or equal to 0") -}}
{{- else if lt (int $backoffLimit) 0 -}}
{{- $problems = concat $problems (list "migrate.backoffLimit must be an integer greater than or equal to 0") -}}
{{- end -}}
{{- $activeDeadline := get $migrate "activeDeadlineSeconds" -}}
{{- if not (include "oac.isInteger" $activeDeadline) -}}
{{- $problems = concat $problems (list "migrate.activeDeadlineSeconds must be an integer greater than 0") -}}
{{- else if le (int $activeDeadline) 0 -}}
{{- $problems = concat $problems (list "migrate.activeDeadlineSeconds must be an integer greater than 0") -}}
{{- end -}}
{{- $ttl := get $migrate "ttlSecondsAfterFinished" -}}
{{- if not (kindIs "invalid" $ttl) -}}
{{- if not (include "oac.isInteger" $ttl) -}}
{{- $problems = concat $problems (list "migrate.ttlSecondsAfterFinished must be null or an integer greater than or equal to 0") -}}
{{- else if lt (int $ttl) 0 -}}
{{- $problems = concat $problems (list "migrate.ttlSecondsAfterFinished must be null or an integer greater than or equal to 0") -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- $config := .Values.config -}}
{{- if not (kindIs "map" $config) -}}
{{- $problems = concat $problems (list "config must be a map") -}}
{{- end -}}

{{- $postgresql := .Values.postgresql -}}
{{- $postgresqlValid := kindIs "map" $postgresql -}}
{{- $postgresqlEnabled := false -}}
{{- $postgresqlAuth := dict -}}
{{- $postgresqlAuthValid := false -}}
{{- if not $postgresqlValid -}}
{{- $problems = concat $problems (list "postgresql must be a map") -}}
{{- else -}}
{{- $postgresqlEnabled = get $postgresql "enabled" -}}
{{- $postgresqlAuth = get $postgresql "auth" -}}
{{- $postgresqlAuthValid = kindIs "map" $postgresqlAuth -}}
{{- if not $postgresqlAuthValid -}}
{{- $problems = concat $problems (list "postgresql.auth must be a map") -}}
{{- end -}}
{{- end -}}

{{- $redis := .Values.redis -}}
{{- $redisValid := kindIs "map" $redis -}}
{{- $redisEnabled := false -}}
{{- $redisAuth := dict -}}
{{- $redisAuthValid := false -}}
{{- if not $redisValid -}}
{{- $problems = concat $problems (list "redis must be a map") -}}
{{- else -}}
{{- $redisEnabled = get $redis "enabled" -}}
{{- $redisAuth = get $redis "auth" -}}
{{- $redisAuthValid = kindIs "map" $redisAuth -}}
{{- if not $redisAuthValid -}}
{{- $problems = concat $problems (list "redis.auth must be a map") -}}
{{- end -}}
{{- end -}}

{{- $secrets := .Values.secrets -}}
{{- $secretsValid := kindIs "map" $secrets -}}
{{- $existing := "" -}}
{{- $existingSecretMode := false -}}
{{- $databaseURL := "" -}}
{{- $redisURL := "" -}}
{{- $agentToken := "" -}}
{{- if not $secretsValid -}}
{{- $problems = concat $problems (list "secrets must be a map") -}}
{{- else -}}
{{- $existingValue := get $secrets "existingSecret" -}}
{{- if not (kindIs "string" $existingValue) -}}
{{- $problems = concat $problems (list "secrets.existingSecret must be a string") -}}
{{- else -}}
{{- $existing = $existingValue -}}
{{- if $existing -}}
{{- $existingSecretMode = true -}}
{{- if not (include "oac.validDNSSubdomain" $existing) -}}
{{- $problems = concat $problems (list "secrets.existingSecret must be a valid Kubernetes Secret name: a lowercase RFC 1123 DNS subdomain of at most 253 characters with dot-separated labels of at most 63 characters; each label must begin and end with a lowercase alphanumeric character and contain only lowercase alphanumeric characters or '-'") -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $databaseURL = get $secrets "databaseUrl" | default "" -}}
{{- $redisURL = get $secrets "redisUrl" | default "" -}}
{{- $agentToken = get $secrets "agentToken" | default "" -}}
{{- if and $existingSecretMode (or $databaseURL $redisURL $agentToken) -}}
{{- $problems = concat $problems (list "secrets.existingSecret and direct secrets.databaseUrl/redisUrl/agentToken are mutually exclusive; put values only in the external Secret") -}}
{{- end -}}
{{- end -}}

{{- if $postgresqlValid -}}
{{- if $postgresqlEnabled -}}
{{- if $postgresqlAuthValid -}}
{{- if not $existingSecretMode -}}
{{- $password := get $postgresqlAuth "password" | default "" -}}
{{- if not $password -}}
{{- $problems = concat $problems (list "postgresql.auth.password is required when the bundled PostgreSQL is enabled") -}}
{{- else if include "oac.hasPlaceholder" $password -}}
{{- $problems = concat $problems (list "postgresql.auth.password contains REPLACE_ME/CHANGE-ME; generate a real password") -}}
{{- end -}}
{{- if get $postgresqlAuth "existingSecret" -}}
{{- $problems = concat $problems (list "postgresql.auth.existingSecret is unsupported while the chart generates DATABASE_URL; disable postgresql.enabled and configure a complete external DATABASE_URL with secrets.existingSecret or secrets.databaseUrl") -}}
{{- end -}}
{{- $username := get $postgresqlAuth "username" -}}
{{- if not (and (kindIs "string" $username) (trim $username)) -}}
{{- $problems = concat $problems (list "postgresql.auth.username must be a non-empty string while the chart generates DATABASE_URL") -}}
{{- end -}}
{{- $database := get $postgresqlAuth "database" -}}
{{- if not (and (kindIs "string" $database) (trim $database)) -}}
{{- $problems = concat $problems (list "postgresql.auth.database must be a non-empty string while the chart generates DATABASE_URL") -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if and $secretsValid $databaseURL -}}
{{- $problems = concat $problems (list "secrets.databaseUrl must be empty while postgresql.enabled=true; configure postgresql.auth instead") -}}
{{- end -}}
{{- if not $existingSecretMode -}}
{{- range $field := list "host" "namespaceOverride" "nameOverride" "fullnameOverride" -}}
{{- $value := get $postgresql $field -}}
{{- if and (not (kindIs "invalid" $value)) (not (kindIs "string" $value)) -}}
{{- $problems = concat $problems (list (printf "postgresql.%s must be a string or null" $field)) -}}
{{- end -}}
{{- end -}}
{{- $postgresqlHost := get $postgresql "host" -}}
{{- $postgresqlHostSet := and (kindIs "string" $postgresqlHost) $postgresqlHost -}}
{{- $postgresqlNamespace := get $postgresql "namespaceOverride" -}}
{{- if and (kindIs "string" $postgresqlNamespace) $postgresqlNamespace (ne $postgresqlNamespace .Release.Namespace) (not $postgresqlHostSet) -}}
{{- $problems = concat $problems (list (printf "postgresql.namespaceOverride=%q differs from the release namespace %q, so an inferred unqualified Service host would be unreachable from the backend; unset postgresql.namespaceOverride or set it to %q, or set postgresql.host to an explicit cross-namespace FQDN such as <service>.<namespace>.svc.cluster.local" $postgresqlNamespace .Release.Namespace .Release.Namespace)) -}}
{{- end -}}
{{- $postgresqlFullname := include "oac.postgresqlFullname" . -}}
{{- if not (include "oac.validDNSLabel" $postgresqlFullname) -}}
{{- $problems = concat $problems (list (printf "The PostgreSQL primary Service name %q derived from postgresql.fullnameOverride, postgresql.nameOverride, or the release name is invalid; it must be a lowercase RFC 1123 label of at most 63 characters" $postgresqlFullname)) -}}
{{- end -}}
{{- if ne (toString (get $globalPostgresqlAuth "password")) "" -}}
{{- $problems = concat $problems (list "global.postgresql.auth.password is unsupported while the chart generates DATABASE_URL; unset it and use postgresql.auth.password, or disable postgresql.enabled and configure a complete external URL") -}}
{{- end -}}
{{- if ne (toString (get $globalPostgresqlAuth "postgresPassword")) "" -}}
{{- $problems = concat $problems (list "global.postgresql.auth.postgresPassword is unsupported while the chart generates DATABASE_URL; unset it or disable postgresql.enabled and configure a complete external URL") -}}
{{- end -}}
{{- if ne (toString (get $globalPostgresqlAuth "username")) "" -}}
{{- $problems = concat $problems (list "global.postgresql.auth.username is unsupported while the chart generates DATABASE_URL because it overrides the local username; unset it and use postgresql.auth.username, or disable postgresql.enabled and configure a complete external URL") -}}
{{- end -}}
{{- if ne (toString (get $globalPostgresqlAuth "database")) "" -}}
{{- $problems = concat $problems (list "global.postgresql.auth.database is unsupported while the chart generates DATABASE_URL because it overrides the local database; unset it and use postgresql.auth.database, or disable postgresql.enabled and configure a complete external URL") -}}
{{- end -}}
{{- if ne (toString (get $globalPostgresqlAuth "existingSecret")) "" -}}
{{- $problems = concat $problems (list "global.postgresql.auth.existingSecret is unsupported while the chart generates DATABASE_URL; unset it and use postgresql.auth.password, or disable postgresql.enabled and configure a complete external URL with secrets.existingSecret or secrets.databaseUrl") -}}
{{- end -}}
{{- if ne (toString (get $globalPostgresql "fullnameOverride")) "" -}}
{{- $problems = concat $problems (list "global.postgresql.fullnameOverride is unsupported while the chart generates DATABASE_URL because the Service host helper cannot model it; use local postgresql.fullnameOverride/nameOverride or postgresql.host") -}}
{{- end -}}
{{- if ne (toString (get $globalPostgresqlServicePorts "postgresql")) "" -}}
{{- $problems = concat $problems (list "global.postgresql.service.ports.postgresql is unsupported while the chart generates DATABASE_URL because the port helper cannot model it; use local postgresql.primary.service.ports.postgresql") -}}
{{- end -}}
{{- $postgresqlTLS := get $postgresql "tls" -}}
{{- if and (kindIs "map" $postgresqlTLS) (get $postgresqlTLS "enabled") -}}
{{- $problems = concat $problems (list "postgresql.tls.enabled=true is unsupported while the chart generates DATABASE_URL with sslmode=disable; disable bundled PostgreSQL TLS or disable postgresql.enabled and configure a complete external URL") -}}
{{- end -}}
{{- $postgresqlArchitecture := get $postgresql "architecture" -}}
{{- if not (and (kindIs "string" $postgresqlArchitecture) (eq $postgresqlArchitecture "standalone")) -}}
{{- $problems = concat $problems (list "non-standalone postgresql.architecture is unsupported while the chart generates DATABASE_URL; disable postgresql.enabled and use secrets.existingSecret or secrets.databaseUrl for the external PostgreSQL URL") -}}
{{- end -}}
{{- end -}}
{{- else if and $secretsValid (not $existingSecretMode) -}}
{{- if not $databaseURL -}}
{{- $problems = concat $problems (list "secrets.databaseUrl is required when postgresql.enabled=false and secrets.existingSecret is empty") -}}
{{- else if not (kindIs "string" $databaseURL) -}}
{{- $problems = concat $problems (list "secrets.databaseUrl must be a connection-string string") -}}
{{- else if not (or (hasPrefix "postgres://" $databaseURL) (hasPrefix "postgresql://" $databaseURL)) -}}
{{- $problems = concat $problems (list "secrets.databaseUrl must start with postgres:// or postgresql://") -}}
{{- else if not (regexMatch (printf "^postgres(ql)?://%s" $urlAuthorityPattern) $databaseURL) -}}
{{- $problems = concat $problems (list "secrets.databaseUrl must include a non-empty URL host") -}}
{{- else if include "oac.hasPlaceholder" $databaseURL -}}
{{- $problems = concat $problems (list "secrets.databaseUrl contains REPLACE_ME/CHANGE-ME; replace it with real connection details") -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- if $redisValid -}}
{{- if $redisEnabled -}}
{{- if $redisAuthValid -}}
{{- if not $existingSecretMode -}}
{{- $password := get $redisAuth "password" | default "" -}}
{{- if not $password -}}
{{- $problems = concat $problems (list "redis.auth.password is required when bundled Redis is enabled") -}}
{{- else if include "oac.hasPlaceholder" $password -}}
{{- $problems = concat $problems (list "redis.auth.password contains REPLACE_ME/CHANGE-ME; generate a real password") -}}
{{- end -}}
{{- if get $redisAuth "existingSecret" -}}
{{- $problems = concat $problems (list "redis.auth.existingSecret is unsupported while the chart generates REDIS_URL; disable redis.enabled and configure a complete external REDIS_URL with secrets.existingSecret or secrets.redisUrl") -}}
{{- end -}}
{{- if eq (get $redisAuth "enabled") false -}}
{{- $problems = concat $problems (list "redis.auth.enabled=false is unsupported while the chart generates an authenticated REDIS_URL; enable Redis AUTH or disable redis.enabled and configure a complete external URL") -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if and $secretsValid $redisURL -}}
{{- $problems = concat $problems (list "secrets.redisUrl must be empty while redis.enabled=true; configure redis.auth instead") -}}
{{- end -}}
{{- if not $existingSecretMode -}}
{{- range $field := list "host" "namespaceOverride" "nameOverride" "fullnameOverride" -}}
{{- $value := get $redis $field -}}
{{- if and (not (kindIs "invalid" $value)) (not (kindIs "string" $value)) -}}
{{- $problems = concat $problems (list (printf "redis.%s must be a string or null" $field)) -}}
{{- end -}}
{{- end -}}
{{- $redisHost := get $redis "host" -}}
{{- $redisHostSet := and (kindIs "string" $redisHost) $redisHost -}}
{{- $redisNamespace := get $redis "namespaceOverride" -}}
{{- if and (kindIs "string" $redisNamespace) $redisNamespace (ne $redisNamespace .Release.Namespace) (not $redisHostSet) -}}
{{- $problems = concat $problems (list (printf "redis.namespaceOverride=%q differs from the release namespace %q, so an inferred unqualified master Service host would be unreachable from the backend; unset redis.namespaceOverride or set it to %q, or set redis.host to an explicit cross-namespace FQDN such as <service>.<namespace>.svc.cluster.local" $redisNamespace .Release.Namespace .Release.Namespace)) -}}
{{- end -}}
{{- $redisFullname := include "oac.redisFullname" . -}}
{{- $redisMasterService := printf "%s-master" $redisFullname -}}
{{- if not (include "oac.validDNSLabel" $redisMasterService) -}}
{{- $problems = concat $problems (list (printf "The Redis master Service name %q derived from redis.fullnameOverride, redis.nameOverride, or the release name is invalid; common.names.fullname is truncated to 63 characters before '-master' is appended, so the final Redis master Service name must itself be a lowercase RFC 1123 label of at most 63 characters" $redisMasterService)) -}}
{{- end -}}
{{- if ne (toString (get $globalRedis "password")) "" -}}
{{- $problems = concat $problems (list "global.redis.password is unsupported while the chart generates REDIS_URL; unset it and use redis.auth.password, or disable redis.enabled and configure a complete external URL") -}}
{{- end -}}
{{- $redisTLS := get $redis "tls" -}}
{{- if and (kindIs "map" $redisTLS) (get $redisTLS "enabled") -}}
{{- $problems = concat $problems (list "redis.tls.enabled=true is unsupported while the chart generates a plain redis:// REDIS_URL; disable bundled Redis TLS or disable redis.enabled and configure a complete external URL") -}}
{{- end -}}
{{- $redisArchitecture := get $redis "architecture" -}}
{{- $redisSentinel := get $redis "sentinel" -}}
{{- $redisSentinelEnabled := false -}}
{{- if kindIs "map" $redisSentinel -}}
{{- $redisSentinelEnabled = get $redisSentinel "enabled" -}}
{{- end -}}
{{- if or (not (and (kindIs "string" $redisArchitecture) (eq $redisArchitecture "standalone"))) $redisSentinelEnabled -}}
{{- $problems = concat $problems (list "replication/Sentinel Redis is unsupported while the chart generates REDIS_URL; disable redis.enabled and use secrets.existingSecret or secrets.redisUrl for the external Redis URL") -}}
{{- end -}}
{{- end -}}
{{- else if and $secretsValid (not $existingSecretMode) -}}
{{- if not $redisURL -}}
{{- $problems = concat $problems (list "secrets.redisUrl is required when redis.enabled=false and secrets.existingSecret is empty") -}}
{{- else if not (kindIs "string" $redisURL) -}}
{{- $problems = concat $problems (list "secrets.redisUrl must be a connection-string string") -}}
{{- else if not (or (hasPrefix "redis://" $redisURL) (hasPrefix "rediss://" $redisURL)) -}}
{{- $problems = concat $problems (list "secrets.redisUrl must start with redis:// or rediss://") -}}
{{- else if not (regexMatch (printf "^rediss?://%s" $urlAuthorityPattern) $redisURL) -}}
{{- $problems = concat $problems (list "secrets.redisUrl must include a non-empty URL host") -}}
{{- else if include "oac.hasPlaceholder" $redisURL -}}
{{- $problems = concat $problems (list "secrets.redisUrl contains REPLACE_ME/CHANGE-ME; replace it with real connection details") -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- if and $secretsValid (not $existingSecretMode) $agentConfigured -}}
{{- if not $agentToken -}}
{{- $problems = concat $problems (list "secrets.agentToken is required when agent.enabled=true or agent.externalURL is set (openssl rand -hex 32)") -}}
{{- else if not (kindIs "string" $agentToken) -}}
{{- $problems = concat $problems (list "secrets.agentToken must be a string containing at least 32 characters") -}}
{{- else if lt (len $agentToken) 32 -}}
{{- $problems = concat $problems (list "secrets.agentToken must contain at least 32 characters; openssl rand -hex 32 produces 64") -}}
{{- else if not (regexMatch "^[!-~]+$" $agentToken) -}}
{{- $problems = concat $problems (list "secrets.agentToken must contain only printable non-whitespace ASCII characters (U+0021 through U+007E), with no surrounding or internal whitespace") -}}
{{- else if include "oac.hasPlaceholder" $agentToken -}}
{{- $problems = concat $problems (list "secrets.agentToken contains REPLACE_ME/CHANGE-ME; generate a real token") -}}
{{- end -}}
{{- end -}}

{{- if $problems -}}
{{- fail (printf "open-ai-canvas values validation failed:\n- %s" (join "\n- " $problems)) -}}
{{- end -}}
{{- end -}}
