{{/* Chart name */}}
{{- define "langbot.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/* Release-qualified name */}}
{{- define "langbot.fullname" -}}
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
{{- define "langbot.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/* Standard labels */}}
{{- define "langbot.labels" -}}
helm.sh/chart: {{ include "langbot.chart" . }}
{{ include "langbot.selectorLabels" . }}
app.kubernetes.io/version: {{ .Values.image.tag | default .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{/* Pod selector labels */}}
{{- define "langbot.selectorLabels" -}}
app.kubernetes.io/name: {{ include "langbot.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/* Single image reference shared by Core, plugin runtime and Box */}}
{{- define "langbot.image" -}}
{{- printf "%s:%s" .Values.image.repository (.Values.image.tag | default .Chart.AppVersion) -}}
{{- end -}}

{{/* True only when service.type is the string NodePort (non-string
     values are rejected by validateValues and must not panic eq) */}}
{{- define "langbot.isNodePort" -}}
{{- if and (kindIs "string" .Values.service.type) (eq .Values.service.type "NodePort") -}}true{{- end -}}
{{- end -}}

{{/* Name of the Secret holding the control-plane tokens */}}
{{- define "langbot.secretName" -}}
{{- default (printf "%s-control" (include "langbot.fullname" .)) .Values.secrets.existingSecret -}}
{{- end -}}

{{/* Name of the ConfigMap */}}
{{- define "langbot.configName" -}}
{{- printf "%s-config" (include "langbot.fullname" .) -}}
{{- end -}}

{{/* PVC claim name. Call with dict:
     (dict "root" . "key" "data" "suffix" "data")
     Existing claim wins; otherwise <fullname>-<suffix>. */}}
{{- define "langbot.claimName" -}}
{{- $existing := "" -}}
{{- with .root.Values.persistence -}}
{{- with index . $.key -}}
{{- $existing = .existingClaim -}}
{{- end -}}
{{- end -}}
{{- default (printf "%s-%s" (include "langbot.fullname" .root) .suffix) $existing -}}
{{- end -}}

{{/* True for exactly 64 lowercase hex characters (openssl rand -hex 32) */}}
{{- define "langbot.isHex64" -}}
{{- if and (kindIs "string" .) (regexMatch "^[0-9a-f]{64}$" .) -}}true{{- end -}}
{{- end -}}

{{/* Placeholder markers rejected wherever a real token is required */}}
{{- define "langbot.hasPlaceholder" -}}
{{- if and (kindIs "string" .) (or (contains "REPLACE_ME" .) (contains "CHANGE-ME" .)) -}}true{{- end -}}
{{- end -}}

{{/*
Fail-fast value validation. Emits nothing on success; aborts rendering with
the full list of problems. Skipped entirely when secrets.existingSecret is
provided — the external Secret owner is then responsible for the keys.
*/}}
{{- define "langbot.validateValues" -}}
{{- $problems := list -}}
{{- if not .Values.secrets.existingSecret -}}
{{- $rt := .Values.secrets.pluginRuntimeControlToken -}}
{{- if not $rt -}}
{{- $problems = concat $problems (list "secrets.pluginRuntimeControlToken is required (openssl rand -hex 32, 64 lowercase hex chars)") -}}
{{- else if include "langbot.hasPlaceholder" $rt -}}
{{- $problems = concat $problems (list "secrets.pluginRuntimeControlToken still contains a REPLACE_ME/CHANGE-ME placeholder; generate a real token with: openssl rand -hex 32") -}}
{{- else if not (include "langbot.isHex64" $rt) -}}
{{- $problems = concat $problems (list "secrets.pluginRuntimeControlToken must be exactly 64 lowercase hex characters (openssl rand -hex 32)") -}}
{{- end -}}
{{- if .Values.box.enabled -}}
{{- $box := .Values.secrets.boxControlToken -}}
{{- if not $box -}}
{{- $problems = concat $problems (list "secrets.boxControlToken is required when box.enabled=true (openssl rand -hex 32, 64 lowercase hex chars)") -}}
{{- else if include "langbot.hasPlaceholder" $box -}}
{{- $problems = concat $problems (list "secrets.boxControlToken still contains a REPLACE_ME/CHANGE-ME placeholder; generate a real token with: openssl rand -hex 32") -}}
{{- else if not (include "langbot.isHex64" $box) -}}
{{- $problems = concat $problems (list "secrets.boxControlToken must be exactly 64 lowercase hex characters (openssl rand -hex 32)") -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if and .Values.ingress.enabled (not .Values.ingress.hosts) -}}
{{- $problems = concat $problems (list "ingress.enabled=true but ingress.hosts is empty; set at least one host") -}}
{{- end -}}
{{- if gt (int .Values.core.replicaCount) 1 -}}
{{- $problems = concat $problems (list "core.replicaCount > 1 is not supported: upstream defaults to SQLite with RWO storage and multi-Core HA requires separate database, identity and runtime-connection planning") -}}
{{- end -}}
{{- if gt (int .Values.pluginRuntime.replicaCount) 1 -}}
{{- $problems = concat $problems (list "pluginRuntime.replicaCount > 1 is not supported: the plugin runtime mounts two RWO PVCs and Core holds a single control WebSocket to it; scaling requires RWX storage and runtime-connection planning") -}}
{{- end -}}
{{- if and .Values.box.enabled (not .Values.box.hostPath.boxRoot) -}}
{{- $problems = concat $problems (list "box.hostPath.boxRoot must be a non-empty absolute path when box.enabled=true") -}}
{{- end -}}
{{- if and .Values.box.enabled (not .Values.box.hostPath.dockerSocket) -}}
{{- $problems = concat $problems (list "box.hostPath.dockerSocket must be a non-empty socket path when box.enabled=true") -}}
{{- end -}}
{{- range $key := list "data" "plugins" "pluginRuntimeData" "pluginRuntimeState" -}}
{{- $block := "" -}}
{{- with $.Values.persistence -}}
{{- with index . $key -}}{{- $block = . -}}{{- end -}}
{{- end -}}
{{- if not $block -}}
{{- $problems = concat $problems (list (printf "persistence.%s must not be null; set existingClaim to reuse a PVC or provide storageClass/accessMode/size" $key)) -}}
{{- end -}}
{{- end -}}
{{- if gt (len (include "langbot.fullname" .)) 48 -}}
{{- $problems = concat $problems (list "release name/nameOverride/fullnameOverride too long: rendered fullname must be <= 48 characters so derived Service DNS labels (<fullname>-plugin-runtime adds 15) stay within the 63-char RFC 1123 label limit") -}}
{{- end -}}
{{- if not (has .Values.service.type (list "ClusterIP" "NodePort" "LoadBalancer")) -}}
{{- $problems = concat $problems (list (printf "service.type %v is invalid; use ClusterIP, NodePort or LoadBalancer" .Values.service.type)) -}}
{{- end -}}
{{- $seenPorts := list -}}
{{- range $port := .Values.service.webhookPorts -}}
{{- if not (or (kindIs "int64" $port) (and (kindIs "float64" $port) (eq $port (float64 (int $port))))) -}}
{{- $problems = concat $problems (list (printf "service.webhookPorts entry %v must be an integer port number" $port)) -}}
{{- else -}}
{{- $port = int $port -}}
{{- if or (lt $port 1) (gt $port 65535) -}}
{{- $problems = concat $problems (list (printf "service.webhookPorts entry %d must be between 1 and 65535" $port)) -}}
{{- else if eq $port 5300 -}}
{{- $problems = concat $problems (list "service.webhookPorts must not contain 5300; that port is used by the web Service port") -}}
{{- else if has $port $seenPorts -}}
{{- $problems = concat $problems (list (printf "service.webhookPorts contains duplicate port %d" $port)) -}}
{{- else -}}
{{- $seenPorts = append $seenPorts $port -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if include "langbot.isNodePort" . -}}
{{- if and .Values.service.nodePorts (not (kindIs "map" .Values.service.nodePorts)) -}}
{{- $problems = concat $problems (list "service.nodePorts must be a map of Service port names to node ports (e.g. \"5300\": 30300), not a list or scalar") -}}
{{- end -}}
{{- if kindIs "map" .Values.service.nodePorts -}}
{{- $seenNodePorts := list -}}
{{- range $key, $np := .Values.service.nodePorts -}}
{{- if not (or (kindIs "int64" $np) (and (kindIs "float64" $np) (eq $np (float64 (int $np))))) -}}
{{- $problems = concat $problems (list (printf "service.nodePorts[%v]=%v must be an integer node port number" $key $np)) -}}
{{- else -}}
{{- $np = int $np -}}
{{- if or (lt $np 30000) (gt $np 32767) -}}
{{- $problems = concat $problems (list (printf "service.nodePorts[%v]=%d must be between 30000 and 32767" $key $np)) -}}
{{- else if has $np $seenNodePorts -}}
{{- $problems = concat $problems (list (printf "service.nodePorts contains duplicate nodePort %d" $np)) -}}
{{- else -}}
{{- $seenNodePorts = append $seenNodePorts $np -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if $problems -}}
{{- fail (printf "langbot chart value validation failed:\n  - %s" (join "\n  - " $problems)) -}}
{{- end -}}
{{- end -}}
