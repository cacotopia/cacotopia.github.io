{{/* vim: set filetype=mustache: */}}

{{/* 名称：默认 <release>-codecast */}}
{{- define "codecast.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "codecast.fullname" -}}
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

{{- define "codecast.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "codecast.labels" -}}
helm.sh/chart: {{ include "codecast.chart" . }}
{{ include "codecast.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{- define "codecast.selectorLabels" -}}
app.kubernetes.io/name: {{ include "codecast.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "codecast.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "codecast.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{/* 镜像引用：支持 digest pin（生产推荐，避免 :latest 静默升级） */}}
{{- define "codecast.image" -}}
{{- $root := index . 0 -}}
{{- $cfg := index . 1 -}}
{{- if $cfg.digest -}}
{{- printf "%s@%s" (printf "%s%s" $root.Values.global.imageRegistry $cfg.repository) $cfg.digest -}}
{{- else -}}
{{- printf "%s%s:%s" (printf "%s%s" $root.Values.global.imageRegistry $cfg.repository) ($cfg.tag | default $root.Chart.AppVersion) -}}
{{- end -}}
{{- end -}}

{{- define "codecast.compLabels" -}}
{{- $root := index . 0 -}}
{{- $component := index . 1 -}}
app.kubernetes.io/name: {{ include "codecast.name" $root }}
app.kubernetes.io/instance: {{ $root.Release.Name }}
app.kubernetes.io/component: {{ $component }}
helm.sh/chart: {{ include "codecast.chart" $root }}
app.kubernetes.io/managed-by: {{ $root.Release.Service }}
{{- end -}}

{{- define "codecast.compSelector" -}}
{{- $root := index . 0 -}}
{{- $component := index . 1 -}}
app.kubernetes.io/name: {{ include "codecast.name" $root }}
app.kubernetes.io/instance: {{ $root.Release.Name }}
app.kubernetes.io/component: {{ $component }}
{{- end -}}

{{/* Convex 后端 Service DNS（代理与 Web/CLI 在集群内也可用） */}}
{{- define "codecast.convexServiceHost" -}}
{{- printf "%s-convex.%s.svc.cluster.local" (include "codecast.fullname" .) .Release.Namespace -}}
{{- end -}}

{{- define "codecast.postgresHost" -}}
{{- printf "%s-postgres.%s.svc.cluster.local" (include "codecast.fullname" .) .Release.Namespace -}}
{{- end -}}

{{/* Secret 名称：允许引用已存在的 Secret（外部 secret 管理） */}}
{{- define "codecast.secretName" -}}
{{- if and .Values.secret.existingSecret .Values.secret.enabled -}}
{{- .Values.secret.existingSecret -}}
{{- else -}}
{{- printf "%s-secret" (include "codecast.fullname" .) -}}
{{- end -}}
{{- end -}}
