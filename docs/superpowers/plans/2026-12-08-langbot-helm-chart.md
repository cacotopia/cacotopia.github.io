# LangBot Helm Chart Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build `charts/langbot`, a Helm chart templating the upstream `docker/kubernetes.yaml` manifest (Core + plugin runtime + Box sandbox, four PVCs, ConfigMap, Secret, Services, optional Ingress) in this repository's omnara/openclaw house style.

**Architecture:** One chart, three Deployments sharing the `rockchin/langbot` image with different commands, Recreate strategy, RWO PVCs (plus hostPath/docker.sock for Box). Non-sensitive env lives in a ConfigMap, the two control-plane tokens in a chart-managed or external Secret, both consumed via `envFrom`. A render-time validation template fails fast on missing/malformed tokens, multi-replica Core, or Ingress without hosts.

**Tech Stack:** Helm 3.22.1 templates (Go templates/sprig), kubeconform v0.8.0 at Kubernetes 1.32.0, Git Bash on Windows, no cluster required (all verification is `helm lint` / `helm template`).

**Spec:** `docs/superpowers/specs/2026-12-08-langbot-helm-chart-design.md` (approved). Branch: `feat/langbot-chart`.

**Two deliberate refinements vs. the spec's values sketch:**
1. A single top-level `podSecurityContext` is applied to all three pods (the per-component `podSecurityContext` keys in the spec sketch are redundant and dropped). Per-component container-level `securityContext` stays.
2. Service webhook `targetPort` is numeric (the container only declares port 2280, so named target ports for 2281–2290 would not resolve).

---

## File structure

```
charts/langbot/
  Chart.yaml                      # chart metadata, version 0.1.0 / appVersion v4.12.0
  values.yaml                     # all defaults, exhaustively commented
  .helmignore                     # standard helm packaging ignores
  README.md                       # user-facing docs
  ci/test-values.yaml             # valid tokens + feature branches for chart-ci
  templates/
    _helpers.tpl                  # names, labels, image, claim/secret helpers, validators
    validate.yaml                 # zero-manifest render-time validation gate
    configmap.yaml                # non-sensitive env, exact upstream key names
    secret.yaml                   # two control tokens; skipped with existingSecret
    pvc.yaml                      # four optional PVCs (existingClaim overrides)
    deployment-core.yaml          # langbot Core, Recreate, 30-min startupProbe
    deployment-plugin-runtime.yaml
    deployment-box.yaml           # whole file behind box.enabled
    svc-core.yaml                 # 5300 + webhook port list, configurable type
    svc-plugin-runtime.yaml       # 5400 ClusterIP
    svc-box.yaml                  # 5410 ClusterIP, behind box.enabled
    ingress.yaml                  # networking.k8s.io/v1, behind ingress.enabled
    NOTES.txt                     # post-install guidance + security warning
```

Conventions mirrored from `charts/omnara-ai/`: helper prefix equals chart name, `selectorLabels` + `app.kubernetes.io/component` labels, `validate.yaml` gate, `<fullname>-config` / `<fullname>-control` naming, empty `image.tag` falls back to `appVersion`.

---

## Task 1: Bootstrap local Helm and kubeconform

No chart code yet. The CI workflow (`/.github/workflows/chart-ci.yml`) uses Helm v3.22.1 and kubeconform v0.8.0; install the same versions into `~/.local/bin`, which is already on this machine's PATH. Nothing is committed.

- [ ] **Step 1: Download and install both binaries**

Run:

```bash
mkdir -p "$HOME/.local/bin"
curl -fsSL -o /tmp/helm.zip https://get.helm.sh/helm-v3.22.1-windows-amd64.zip
unzip -q -o /tmp/helm.zip -d /tmp/helm-dist
cp /tmp/helm-dist/windows-amd64/helm.exe "$HOME/.local/bin/"
curl -fsSL -L -o /tmp/kubeconform.zip https://github.com/yannh/kubeconform/releases/download/v0.8.0/kubeconform-windows-amd64.zip
unzip -q -o /tmp/kubeconform.zip -d /tmp/kubeconform-dist
cp /tmp/kubeconform-dist/kubeconform.exe "$HOME/.local/bin/"
```

- [ ] **Step 2: Verify the tools resolve**

Run:

```bash
helm version --short
kubeconform -v
```

Expected: first line contains `v3.22.1`, second prints `v0.8.0`. If `helm` is not found, open a new shell so PATH is re-read.

---

## Task 2: Chart skeleton — Chart.yaml, .helmignore, values.yaml, CI values

**Files:**
- Create: `charts/langbot/Chart.yaml`
- Create: `charts/langbot/.helmignore`
- Create: `charts/langbot/values.yaml`
- Create: `charts/langbot/ci/test-values.yaml`

- [ ] **Step 1: Create Chart.yaml**

`charts/langbot/Chart.yaml`:

```yaml
apiVersion: v2
name: langbot
description: LangBot AI chatbot and agent platform on Kubernetes
type: application
version: 0.1.0
# image.tag falls back to this value when left empty; pinned to a concrete
# upstream release so installs are reproducible and rollbacks are safe
appVersion: "v4.12.0"
# Target clusters: Kubernetes >= 1.27 (networking.k8s.io/v1 Ingress)
kubeVersion: ">=1.27-0"
home: https://langbot.app
icon: https://langbot.app/docs/langbot-logo.png
sources:
  - https://github.com/langbot-app/LangBot
maintainers:
  - name: cacotopia
    url: https://github.com/cacotopia
keywords:
  - langbot
  - ai-agent
  - chatbot
  - self-hosted
```

- [ ] **Step 2: Create .helmignore**

`charts/langbot/.helmignore`:

```text
# Patterns to ignore when packaging the chart.
.DS_Store
# Common VCS dirs
.git/
.gitignore
.bzr/
.bzrignore
.hg/
.hgignore
.svn/
# Common backup files
*.swp
*.bak
*.tmp
*.orig
*~
# Various IDEs
.project
.idea/
*.tmproj
.vscode/
```

- [ ] **Step 3: Create values.yaml**

`charts/langbot/values.yaml`:

```yaml
# =============================================================================
# LangBot Helm Chart
# Minimum viable deployment: fill in the two control-plane tokens below (or
# point secrets.existingSecret at an externally managed Secret), then run
# helm install. The Box sandbox is enabled by default and mounts the node
# Docker socket — read the box.* comments before installing on a shared
# cluster.
# =============================================================================

image:
  repository: "rockchin/langbot"
  # Empty falls back to Chart.yaml appVersion. Variant images use a suffix
  # tag, e.g. "v4.12.0-milvus", "v4.12.0-seekdb" or "v4.12.0-valkey"; the
  # plugin runtime and Box keep the default image even when Core uses a
  # suffix.
  tag: ""
  pullPolicy: IfNotPresent

imagePullSecrets: []
nameOverride: ""
fullnameOverride: ""

# -----------------------------------------------------------------------------
# Non-sensitive configuration (rendered into the ConfigMap)
# -----------------------------------------------------------------------------
config:
  timezone: "Asia/Shanghai"
  # Process-wide blocking-work admission. Upstream ships both the SYSTEM__*
  # and LANGBOT_BLOCKING_EXECUTOR_* env names with the same values.
  blockingExecutor:
    maxWorkers: "8"
    maxPending: "128"
    maxInflightPerScope: "4"
  skillsRoot: "/app/data/skills"
  # BOX__DOCKER__CPU_LIMIT_ENABLED (docker-compose parity, Core only)
  boxDockerCpuLimitEnabled: "true"

# -----------------------------------------------------------------------------
# Sensitive configuration (rendered into the Secret).
# Generate each token with: openssl rand -hex 32   (64 lowercase hex chars).
# When secrets.existingSecret is set this chart creates no Secret; the
# external Secret must contain the same keys and token validation is skipped.
# -----------------------------------------------------------------------------
secrets:
  existingSecret: ""
  pluginRuntimeControlToken: ""
  # Required only while box.enabled=true
  boxControlToken: ""

# -----------------------------------------------------------------------------
# Box sandbox runtime. Optional upstream, enabled here for manifest parity.
# It mounts the node Docker socket and a hostPath, which effectively gives
# the sandbox root on the node. Pin it to a dedicated tainted node pool via
# nodeSelector/tolerations, or set enabled=false — Core then renders with
# BOX__ENABLED=false and no hostPath/docker.sock resources are created.
# -----------------------------------------------------------------------------
box:
  enabled: true
  hostPath:
    # This exact absolute path must be identical on the node, inside the
    # Box container, and inside every sandbox container it spawns: the node
    # dockerd resolves bind mounts against the node filesystem.
    boxRoot: "/app/data/box"
    dockerSocket: "/var/run/docker.sock"
  resources:
    requests:
      cpu: "100m"
      memory: "256Mi"
    limits:
      cpu: "1000m"
      memory: "1Gi"
  extraEnv: []
  nodeSelector: {}
  tolerations: []
  affinity: {}

# -----------------------------------------------------------------------------
# Persistent storage: four RWO PVCs matching the upstream manifest.
# existingClaim reuses a pre-provisioned PVC and skips chart creation.
# Empty storageClass means the cluster default StorageClass.
# -----------------------------------------------------------------------------
persistence:
  data:
    existingClaim: ""
    storageClass: ""
    accessMode: "ReadWriteOnce"
    size: "10Gi"
  plugins:
    existingClaim: ""
    storageClass: ""
    accessMode: "ReadWriteOnce"
    size: "5Gi"
  pluginRuntimeData:
    existingClaim: ""
    storageClass: ""
    accessMode: "ReadWriteOnce"
    size: "5Gi"
  pluginRuntimeState:
    existingClaim: ""
    storageClass: ""
    accessMode: "ReadWriteOnce"
    size: "5Gi"

# -----------------------------------------------------------------------------
# Long-running services. Core stays single-replica on purpose: upstream
# defaults to SQLite with RWO storage, and multi-Core HA needs separate
# database, instance-identity and runtime-connection planning.
# -----------------------------------------------------------------------------
core:
  replicaCount: 1
  resources:
    requests:
      cpu: "500m"
      memory: "1Gi"
    limits:
      cpu: "2000m"
      memory: "4Gi"
  extraEnv: []
  nodeSelector: {}
  tolerations: []
  affinity: {}
  # Container-level security context only; pod-level settings live in the
  # top-level podSecurityContext applied to every workload.
  securityContext: {}

pluginRuntime:
  replicaCount: 1
  resources:
    requests:
      cpu: "250m"
      memory: "512Mi"
    limits:
      cpu: "1000m"
      memory: "2Gi"
  extraEnv: []
  nodeSelector: {}
  tolerations: []
  affinity: {}
  securityContext: {}

# Applied to all three pods. Intentionally empty by default: the Box
# workload requires hostPath + docker.sock and the upstream image documents
# no non-root uid. Set hardening here when your cluster policy requires it.
podSecurityContext: {}

service:
  # ClusterIP | NodePort | LoadBalancer — collapses upstream's three
  # commented-out Service alternatives into one configurable object.
  type: ClusterIP
  # Webhook callback ports, rendered as discrete Service ports.
  webhookPorts:
    - 2280
    - 2281
    - 2282
    - 2283
    - 2284
    - 2285
    - 2286
    - 2287
    - 2288
    - 2289
    - 2290
  # Explicit nodePort numbers keyed by port as strings, e.g.
  # {"5300": 30300, "2280": 30280}. Only used when type=NodePort; empty
  # lets Kubernetes allocate node ports.
  nodePorts: {}
  annotations: {}

ingress:
  enabled: false
  className: "nginx"
  annotations: {}
  # Required (non-empty) when enabled, enforced at render time.
  hosts: []
  tls: []
```

- [ ] **Step 4: Create CI test values**

`charts/langbot/ci/test-values.yaml` (two distinct valid 64-hex tokens; also exercises Ingress and NodePort branches so chart-ci covers them):

```yaml
# CI test values: satisfy required-token validation and exercise optional
# branches (Ingress, NodePort). Pipeline use only, not a production config.
secrets:
  pluginRuntimeControlToken: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  boxControlToken: "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"

ingress:
  enabled: true
  hosts:
    - langbot.example.com

service:
  type: NodePort
  nodePorts:
    "5300": 30300
    "2280": 30280
```

- [ ] **Step 5: Verify the skeleton lints (templates do not exist yet)**

Run:

```bash
helm lint charts/langbot
```

Expected: `[INFO] Chart.yaml: icon is recommended` is absent (icon is set) and output ends with `1 chart(s) linted, 0 chart(s) failed`. Warnings about no templates are acceptable at this stage.

- [ ] **Step 6: Commit**

```bash
git add charts/langbot
git commit -m "feat(langbot): chart skeleton with values and CI test values"
```

---

## Task 3: Helpers and render-time validation

**Files:**
- Create: `charts/langbot/templates/_helpers.tpl`
- Create: `charts/langbot/templates/validate.yaml`

- [ ] **Step 1: Write the failing tests (validation must reject bad values)**

Run, from the repo root:

```bash
helm template langbot charts/langbot > /tmp/lb-no-values.log 2>&1; grep -q "pluginRuntimeControlToken is required" /tmp/lb-no-values.log && echo "PASS: missing tokens rejected"
helm template langbot charts/langbot --set secrets.pluginRuntimeControlToken=short --set secrets.boxControlToken=short > /tmp/lb-bad-hex.log 2>&1; grep -q "64 lowercase hex characters" /tmp/lb-bad-hex.log && echo "PASS: bad hex rejected"
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set core.replicaCount=2 > /tmp/lb-replica.log 2>&1; grep -q "replicaCount > 1 is not supported" /tmp/lb-replica.log && echo "PASS: multi-replica rejected"
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set ingress.enabled=true --set ingress.hosts=null > /tmp/lb-ingress.log 2>&1; grep -q "ingress.hosts is empty" /tmp/lb-ingress.log && echo "PASS: hostless ingress rejected"
```

Note: use `--set ingress.hosts=null`, not `--set 'ingress.hosts={}'` — Helm 3.22 parses the latter into `[""]` (a list containing one empty string), which is truthy and bypasses the empty-list check.

Expected now: four `PASS` lines do NOT appear (templates do not exist yet; helm fails with `no templates`).

- [ ] **Step 2: Create _helpers.tpl**

`charts/langbot/templates/_helpers.tpl`:

```gotemplate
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
     Existing claim wins; otherwise <fullname>-<suffix>.
     Nested `with` guards keep this nil-safe when a user nulls an entire
     persistence block (e.g. --set persistence.data=null). */}}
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
{{- if and .Values.box.enabled (not .Values.box.hostPath.boxRoot) -}}
{{- $problems = concat $problems (list "box.hostPath.boxRoot must be a non-empty absolute path when box.enabled=true") -}}
{{- end -}}
{{- if and .Values.box.enabled (not .Values.box.hostPath.dockerSocket) -}}
{{- $problems = concat $problems (list "box.hostPath.dockerSocket must be a non-empty socket path when box.enabled=true") -}}
{{- end -}}
{{- if $problems -}}
{{- fail (printf "langbot chart value validation failed:\n  - %s" (join "\n  - " $problems)) -}}
{{- end -}}
{{- end -}}
```

- [ ] **Step 3: Create validate.yaml**

`charts/langbot/templates/validate.yaml`:

```gotemplate
{{/* Render-time validation gate: produces no manifest, fails fast on bad values */}}
{{- include "langbot.validateValues" . -}}
```

- [ ] **Step 4: Re-run the four negative tests**

Run the same command block from Step 1. Expected: all four lines print `PASS`.

- [ ] **Step 5: Verify valid values render without error and produce no manifest from the gate itself**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --kube-version 1.32.0 | grep -c "^kind:"
```

Expected: `0` (no resource templates exist yet; validate.yaml emits nothing).

- [ ] **Step 6: Commit**

```bash
git add charts/langbot/templates
git commit -m "feat(langbot): add template helpers and render-time value validation"
```

---

## Task 4: ConfigMap and Secret

**Files:**
- Create: `charts/langbot/templates/configmap.yaml`
- Create: `charts/langbot/templates/secret.yaml`

- [ ] **Step 1: Create configmap.yaml**

`charts/langbot/templates/configmap.yaml`:

```gotemplate
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ include "langbot.configName" . }}
  labels:
    {{- include "langbot.labels" . | nindent 4 }}
data:
  TZ: {{ .Values.config.timezone | quote }}
  PLUGIN__RUNTIME_WS_URL: {{ printf "ws://%s-plugin-runtime:5400/control/ws" (include "langbot.fullname" .) | quote }}
  SYSTEM__BLOCKING_EXECUTOR__MAX_WORKERS: {{ .Values.config.blockingExecutor.maxWorkers | quote }}
  SYSTEM__BLOCKING_EXECUTOR__MAX_PENDING: {{ .Values.config.blockingExecutor.maxPending | quote }}
  SYSTEM__BLOCKING_EXECUTOR__MAX_INFLIGHT_PER_SCOPE: {{ .Values.config.blockingExecutor.maxInflightPerScope | quote }}
  LANGBOT_BLOCKING_EXECUTOR_MAX_WORKERS: {{ .Values.config.blockingExecutor.maxWorkers | quote }}
  LANGBOT_BLOCKING_EXECUTOR_MAX_PENDING: {{ .Values.config.blockingExecutor.maxPending | quote }}
  LANGBOT_BLOCKING_EXECUTOR_MAX_INFLIGHT_PER_SCOPE: {{ .Values.config.blockingExecutor.maxInflightPerScope | quote }}
  {{- if .Values.box.enabled }}
  BOX__RUNTIME__ENDPOINT: {{ printf "ws://%s-box:5410" (include "langbot.fullname" .) | quote }}
  {{- else }}
  BOX__ENABLED: "false"
  {{- end }}
```

- [ ] **Step 2: Create secret.yaml**

`charts/langbot/templates/secret.yaml`:

```gotemplate
{{- if not .Values.secrets.existingSecret }}
apiVersion: v1
kind: Secret
metadata:
  name: {{ include "langbot.secretName" . }}
  labels:
    {{- include "langbot.labels" . | nindent 4 }}
type: Opaque
stringData:
  LANGBOT_PLUGIN_RUNTIME_CONTROL_TOKEN: {{ .Values.secrets.pluginRuntimeControlToken | quote }}
  {{- if .Values.box.enabled }}
  LANGBOT_BOX_CONTROL_TOKEN: {{ .Values.secrets.boxControlToken | quote }}
  {{- end }}
{{- end }}
```

- [ ] **Step 3: Assert ConfigMap content with Box enabled**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml | grep -E "PLUGIN__RUNTIME_WS_URL|BOX__RUNTIME__ENDPOINT|BOX__ENABLED|SYSTEM__BLOCKING_EXECUTOR__MAX_WORKERS"
```

Expected output (release name `langbot`, fullname `langbot`):

```text
  PLUGIN__RUNTIME_WS_URL: "ws://langbot-plugin-runtime:5400/control/ws"
  SYSTEM__BLOCKING_EXECUTOR__MAX_WORKERS: "8"
  BOX__RUNTIME__ENDPOINT: "ws://langbot-box:5410"
```

`BOX__ENABLED` must NOT appear.

- [ ] **Step 4: Assert the Box-disabled branch and Secret shape**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set box.enabled=false | grep -E "BOX__ENABLED|BOX__RUNTIME__ENDPOINT|LANGBOT_BOX_CONTROL_TOKEN"
```

Expected:

```text
  BOX__ENABLED: "false"
```

No `BOX__RUNTIME__ENDPOINT` and no `LANGBOT_BOX_CONTROL_TOKEN` anywhere. The Secret itself still renders (it holds the plugin-runtime token), now with exactly one key:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set box.enabled=false | sed -n '/kind: Secret/,/^---/p' | grep -oE "LANGBOT_[A-Z_]+" | sort -u
```

Expected:

```text
LANGBOT_PLUGIN_RUNTIME_CONTROL_TOKEN
```

- [ ] **Step 5: Assert existingSecret suppresses the Secret**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set secrets.existingToken=x --set secrets.existingSecret=external-tokens | grep -c "kind: Secret"
```

Expected: `0`.

- [ ] **Step 6: Commit**

```bash
git add charts/langbot/templates
git commit -m "feat(langbot): add ConfigMap and control-token Secret"
```

---

## Task 5: Four persistent volume claims

**Files:**
- Create: `charts/langbot/templates/pvc.yaml`

- [ ] **Step 1: Create pvc.yaml**

`charts/langbot/templates/pvc.yaml`:

```gotemplate
{{- if not .Values.persistence.data.existingClaim }}
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: {{ include "langbot.fullname" . }}-data
  labels:
    {{- include "langbot.labels" . | nindent 4 }}
spec:
  accessModes:
    - {{ .Values.persistence.data.accessMode }}
  {{- with .Values.persistence.data.storageClass }}
  storageClassName: {{ . | quote }}
  {{- end }}
  resources:
    requests:
      storage: {{ .Values.persistence.data.size }}
{{- end }}
{{- if not .Values.persistence.plugins.existingClaim }}
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: {{ include "langbot.fullname" . }}-plugins
  labels:
    {{- include "langbot.labels" . | nindent 4 }}
spec:
  accessModes:
    - {{ .Values.persistence.plugins.accessMode }}
  {{- with .Values.persistence.plugins.storageClass }}
  storageClassName: {{ . | quote }}
  {{- end }}
  resources:
    requests:
      storage: {{ .Values.persistence.plugins.size }}
{{- end }}
{{- if not .Values.persistence.pluginRuntimeData.existingClaim }}
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: {{ include "langbot.fullname" . }}-plugin-runtime-data
  labels:
    {{- include "langbot.labels" . | nindent 4 }}
spec:
  accessModes:
    - {{ .Values.persistence.pluginRuntimeData.accessMode }}
  {{- with .Values.persistence.pluginRuntimeData.storageClass }}
  storageClassName: {{ . | quote }}
  {{- end }}
  resources:
    requests:
      storage: {{ .Values.persistence.pluginRuntimeData.size }}
{{- end }}
{{- if not .Values.persistence.pluginRuntimeState.existingClaim }}
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: {{ include "langbot.fullname" . }}-plugin-runtime-state
  labels:
    {{- include "langbot.labels" . | nindent 4 }}
spec:
  accessModes:
    - {{ .Values.persistence.pluginRuntimeState.accessMode }}
  {{- with .Values.persistence.pluginRuntimeState.storageClass }}
  storageClassName: {{ . | quote }}
  {{- end }}
  resources:
    requests:
      storage: {{ .Values.persistence.pluginRuntimeState.size }}
{{- end }}
```

- [ ] **Step 2: Assert all four PVCs render with the upstream sizes**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml | sed -n '/kind: PersistentVolumeClaim/,/^---/p' | grep -E "name: langbot-|storage:|ReadWriteOnce"
```

Expected: four claims named `langbot-data` (10Gi), `langbot-plugins` (5Gi), `langbot-plugin-runtime-data` (5Gi), `langbot-plugin-runtime-state` (5Gi), each `ReadWriteOnce`, and no `storageClassName` lines (empty = cluster default).

- [ ] **Step 3: Assert storageClass and existingClaim behavior**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set persistence.data.storageClass=fast-ssd | sed -n '/name: langbot-data$/,/^---/p' | grep storageClassName
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set persistence.data.existingClaim=prebuilt-data | grep -c "kind: PersistentVolumeClaim"
```

Expected: first prints `storageClassName: "fast-ssd"`; second prints `3` (the data PVC is skipped, the other three remain).

- [ ] **Step 4: Lint and schema-validate**

```bash
helm lint charts/langbot
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --kube-version 1.32.0 | kubeconform -kubernetes-version 1.32.0 -ignore-missing-schemas -summary
```

Expected: lint `0 chart(s) failed`; kubeconform Valid 6, Invalid 0.

- [ ] **Step 5: Null-block validation hardening (Task 5 review carry-forward)**

A nulled persistence block (e.g. `--set persistence.data=null`) makes
`pvc.yaml` panic with an opaque Go nil-pointer error, defeating the
nil-safety intent of the Task 3 `claimName` fix. Add a friendly fail-fast
check inside `langbot.validateValues` in
`charts/langbot/templates/_helpers.tpl`, immediately before the final
`{{- if $problems -}}` block. The outer `with` keeps the check safe when
the whole `persistence` map is null:

```gotemplate
{{- range $key := list "data" "plugins" "pluginRuntimeData" "pluginRuntimeState" -}}
{{- $block := "" -}}
{{- with $.Values.persistence -}}
{{- with index . $key -}}{{- $block = . -}}{{- end -}}
{{- end -}}
{{- if not $block -}}
{{- $problems = concat $problems (list (printf "persistence.%s must not be null; set existingClaim to reuse a PVC or provide storageClass/accessMode/size" $key)) -}}
{{- end -}}
{{- end -}}
```

Also port the storageClassName immutability note into the persistence
header comment in `charts/langbot/values.yaml`, replacing the line
`# Empty storageClass means the cluster default StorageClass.` with:

```text
# Empty storageClass means the cluster default StorageClass. With no default
# SC, or a typo in the name, the PVC stays Pending forever (storageClassName
# is immutable on a PVC: delete the unbound PVC and recreate it).
```

Verify:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set persistence.data=null > /tmp/lb-pnull.log 2>&1; grep -q "persistence.data must not be null" /tmp/lb-pnull.log && echo "PASS: null block friendly error"
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set persistence=null > /tmp/lb-pallnull.log 2>&1; grep -q "persistence.pluginRuntimeState must not be null" /tmp/lb-pallnull.log && echo "PASS: null persistence map"
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set persistence.data.existingClaim=prebuilt-data | grep -c "kind: PersistentVolumeClaim"
```

Expected: two PASS lines, then `3` (existingClaim path unaffected). Re-run
the Step 4 lint/kubeconform commands — still 0 failures / 6 valid.

- [ ] **Step 6: Commit**

```bash
git add charts/langbot/templates charts/langbot/values.yaml
git commit -m "feat(langbot): add four configurable PVCs"
```

---

## Task 6: Core Deployment and Service

**Files:**
- Create: `charts/langbot/templates/deployment-core.yaml`
- Create: `charts/langbot/templates/svc-core.yaml`

- [ ] **Step 1: Create deployment-core.yaml**

`charts/langbot/templates/deployment-core.yaml` (probes, timings and resources match the upstream manifest verbatim; only Recreate strategy, labels and env plumbing are templated):

```gotemplate
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ include "langbot.fullname" . }}
  labels:
    {{- include "langbot.labels" . | nindent 4 }}
    app.kubernetes.io/component: core
spec:
  replicas: {{ .Values.core.replicaCount }}
  # Recreate avoids two Core pods fighting over the single plugin-runtime
  # control connection during a rolling update.
  strategy:
    type: Recreate
  selector:
    matchLabels:
      {{- include "langbot.selectorLabels" . | nindent 6 }}
      app.kubernetes.io/component: core
  template:
    metadata:
      labels:
        {{- include "langbot.selectorLabels" . | nindent 8 }}
        app.kubernetes.io/component: core
    spec:
      {{- with .Values.podSecurityContext }}
      securityContext:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.imagePullSecrets }}
      imagePullSecrets:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      containers:
        - name: langbot
          image: {{ include "langbot.image" . | quote }}
          imagePullPolicy: {{ .Values.image.pullPolicy }}
          envFrom:
            - configMapRef:
                name: {{ include "langbot.configName" . }}
            - secretRef:
                name: {{ include "langbot.secretName" . }}
          env:
            - name: SKILLS__ROOT
              value: {{ .Values.config.skillsRoot | quote }}
            - name: BOX__DOCKER__CPU_LIMIT_ENABLED
              value: {{ .Values.config.boxDockerCpuLimitEnabled | quote }}
            {{- with .Values.core.extraEnv }}
            {{- toYaml . | nindent 12 }}
            {{- end }}
          ports:
            - name: web
              containerPort: 5300
              protocol: TCP
            # The app binds the full 2280-2290 webhook range; only the range
            # start is declared here, the Service exposes every port.
            - name: webhook-start
              containerPort: 2280
              protocol: TCP
          # Legacy content import finishes before the HTTP port opens; the
          # upstream manifest allows ~30 minutes (10s * 180 failures).
          startupProbe:
            httpGet:
              path: /healthz
              port: web
            periodSeconds: 10
            timeoutSeconds: 5
            failureThreshold: 180
          livenessProbe:
            httpGet:
              path: /healthz
              port: web
            initialDelaySeconds: 60
            periodSeconds: 10
            timeoutSeconds: 5
            failureThreshold: 3
          readinessProbe:
            httpGet:
              path: /healthz
              port: web
            initialDelaySeconds: 30
            periodSeconds: 5
            timeoutSeconds: 3
            failureThreshold: 3
          volumeMounts:
            - name: data
              mountPath: /app/data
            - name: plugins
              mountPath: /app/plugins
          {{- with .Values.core.resources }}
          resources:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with .Values.core.securityContext }}
          securityContext:
            {{- toYaml . | nindent 12 }}
          {{- end }}
      volumes:
        - name: data
          persistentVolumeClaim:
            claimName: {{ include "langbot.claimName" (dict "root" . "key" "data" "suffix" "data") }}
        - name: plugins
          persistentVolumeClaim:
            claimName: {{ include "langbot.claimName" (dict "root" . "key" "plugins" "suffix" "plugins") }}
      {{- with .Values.core.nodeSelector }}
      nodeSelector:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.core.tolerations }}
      tolerations:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.core.affinity }}
      affinity:
        {{- toYaml . | nindent 8 }}
      {{- end }}
```

- [ ] **Step 2: Create svc-core.yaml**

`charts/langbot/templates/svc-core.yaml`:

```gotemplate
apiVersion: v1
kind: Service
metadata:
  name: {{ include "langbot.fullname" . }}
  labels:
    {{- include "langbot.labels" . | nindent 4 }}
    app.kubernetes.io/component: core
  {{- with .Values.service.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  type: {{ .Values.service.type }}
  selector:
    {{- include "langbot.selectorLabels" . | nindent 4 }}
    app.kubernetes.io/component: core
  ports:
    - name: web
      port: 5300
      targetPort: web
      protocol: TCP
      {{- if include "langbot.isNodePort" . }}
      {{- with (get .Values.service.nodePorts "5300") }}
      nodePort: {{ . }}
      {{- end }}
      {{- end }}
    # Numeric targetPort: only 2280 is a named container port, the rest of
    # the range is bound by the app but not individually declared.
    {{- range $port := .Values.service.webhookPorts }}
    - name: webhook-{{ $port }}
      port: {{ $port }}
      targetPort: {{ $port }}
      protocol: TCP
      {{- if include "langbot.isNodePort" $ }}
      {{- with (get $.Values.service.nodePorts (toString $port)) }}
      nodePort: {{ . }}
      {{- end }}
      {{- end }}
    {{- end }}
```

The `langbot.isNodePort` helper (add it to `_helpers.tpl` near
`langbot.image`) keeps the string type check in one place so a non-string
`service.type` never reaches Go's `eq` and panics:

```gotemplate
{{/* True only when service.type is the string NodePort (non-string
     values are rejected by validateValues and must not panic eq) */}}
{{- define "langbot.isNodePort" -}}
{{- if and (kindIs "string" .Values.service.type) (eq .Values.service.type "NodePort") -}}true{{- end -}}
{{- end -}}
```

- [ ] **Step 3: Assert Deployment essentials**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml | sed -n '/kind: Deployment/,/^---/p' | grep -E "name: langbot$|image:|strategy:|Recreate|failureThreshold: 180|mountPath: /app/data|mountPath: /app/plugins|claimName:"
```

Expected: image `rockchin/langbot:v4.12.0` (tag falls back to appVersion), `type: Recreate`, `failureThreshold: 180`, both mount paths, and claim names `langbot-data` / `langbot-plugins`.

- [ ] **Step 4: Assert Service ports and NodePort mapping**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml | sed -n '/kind: Service/,/^---/p' | grep -E "type:|name: web$|nodePort|webhook-2290" | head -8
```

Expected: `type: NodePort`, `nodePort: 30300` under the web port, `nodePort: 30280` under webhook-2280, and a `webhook-2290` entry without a nodePort.

- [ ] **Step 5: Assert image tag override and existingClaim wiring**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set image.tag=v4.12.0-milvus --set persistence.data.existingClaim=prebuilt-data | grep -E "image:|claimName:"
```

Expected: image `rockchin/langbot:v4.12.0-milvus` and the data volume referencing `claimName: prebuilt-data`.

- [ ] **Step 6: Schema-validate what exists so far**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --kube-version 1.32.0 | kubeconform -kubernetes-version 1.32.0 -ignore-missing-schemas -summary
```

Expected: `0 <invalid>` and a non-zero `valid` count.

- [ ] **Step 7: Add the fullname-length DNS guard and Service input validation (Task 4/6 review carry-forwards)**

Service names are derived as `<fullname>`, `<fullname>-plugin-runtime` and
`<fullname>-box`. A single DNS label must not exceed 63 characters, and the
longest suffix (`-plugin-runtime`) is 15 characters, so the rendered
fullname must be at most 48 characters. Add these checks inside
`langbot.validateValues` in `charts/langbot/templates/_helpers.tpl`,
immediately before the final `{{- if $problems -}}` block:

```gotemplate
{{- if gt (len (include "langbot.fullname" .)) 48 -}}
{{- $problems = concat $problems (list "release name/nameOverride/fullnameOverride too long: rendered fullname must be <= 48 characters so derived Service DNS labels (<fullname>-plugin-runtime adds 15) stay within the 63-char RFC 1123 label limit") -}}
{{- end -}}
{{- if not (has .Values.service.type (list "ClusterIP" "NodePort" "LoadBalancer")) -}}
{{- $problems = concat $problems (list (printf "service.type %v is invalid; use ClusterIP, NodePort or LoadBalancer" .Values.service.type)) -}}
{{- end -}}
{{- /* Helm coalesces YAML integers to float64 while --set integers arrive as
     int64; accept either integral type (rejecting fractional values) and
     normalize with int before comparisons. */ -}}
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
{{- $seenNodePorts := list -}}
{{- range $key, $np := .Values.service.nodePorts -}}
{{- if not (or (kindIs "int64" $np) (and (kindIs "float64" $np) (eq $np (float64 (int $np))))) -}}
{{- $problems = concat $problems (list (printf "service.nodePorts[%s]=%v must be an integer node port number" $key $np)) -}}
{{- else -}}
{{- $np = int $np -}}
{{- if or (lt $np 30000) (gt $np 32767) -}}
{{- $problems = concat $problems (list (printf "service.nodePorts[%s]=%d must be between 30000 and 32767" $key $np)) -}}
{{- else if has $np $seenNodePorts -}}
{{- $problems = concat $problems (list (printf "service.nodePorts contains duplicate nodePort %d" $np)) -}}
{{- else -}}
{{- $seenNodePorts = append $seenNodePorts $np -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
```

Also move the "Numeric targetPort" comment in
`charts/langbot/templates/svc-core.yaml` from inside the `range` body to
just above the `{{- range $port := .Values.service.webhookPorts }}` line,
so the rendered Service does not repeat the comment 11 times.

Verify both sides of the boundary and the new validation:

```bash
# 49-char fullname must fail (49 + 15 = 64 > 63)
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set fullnameOverride=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa > /tmp/lb-long.log 2>&1; grep -q "must be <= 48 characters" /tmp/lb-long.log && echo "PASS: 49-char fullname rejected"
# 48-char fullname must render (48 + 15 = 63, exactly at the RFC 1123 limit)
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set fullnameOverride=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa > /tmp/lb-ok.log 2>&1 && echo "PASS: 48-char fullname accepted"
# Service validation
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set service.type=Wibble > /tmp/lb-type.log 2>&1; grep -q "service.type" /tmp/lb-type.log && echo "PASS: bad type rejected"
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set 'service.webhookPorts[0]=5300' > /tmp/lb-5300.log 2>&1; grep -q "must not contain 5300" /tmp/lb-5300.log && echo "PASS: 5300 collision rejected"
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set 'service.webhookPorts={2280,2280}' > /tmp/lb-dup.log 2>&1; grep -q "duplicate port 2280" /tmp/lb-dup.log && echo "PASS: duplicate rejected"
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set 'service.nodePorts.5300=80' > /tmp/lb-np.log 2>&1; grep -q "must be between 30000 and 32767" /tmp/lb-np.log && echo "PASS: nodePort range rejected"
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set 'service.webhookPorts={}' > /tmp/lb-null.log 2>&1; grep -q "must be an integer port number" /tmp/lb-null.log && echo "PASS: null entry friendly error"
# Non-string service.type must produce the friendly enum message, not a Go eq panic
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set-json 'service.type=123' > /tmp/lb-type-num.log 2>&1; grep -q "service.type" /tmp/lb-type-num.log && ! grep -q "incompatible types" /tmp/lb-type-num.log && echo "PASS: non-string type friendly error"
```

(Override lengths: 49 a's in the first command, 48 a's in the second —
count carefully.) Expected: eight PASS lines. Re-run `helm lint
charts/langbot` (0 failures) and the kubeconform command from Step 6; the
normal CI render must still produce 8 resources.

Two Helm 3.22 runtime quirks shape this validation:

- YAML integers coalesce through JSON as `float64`, while `--set`
  integers arrive as `int64`, so the integer check accepts either type
  and rejects fractional values (`eq $port (float64 (int $port))`), then
  normalizes with `int`. A naive `kindIs "int64"` rejects every port
  listed in a values file.
- `--set 'webhookPorts[1]=x'` replaces the whole list with
  `[null, x]` rather than merging an index, so duplicate tests use the
  brace form `{2280,2280}` (or `--set-json`); the null element produced
  by `={}` is caught by the integer check with a friendly message.

- [ ] **Step 8: Commit**

```bash
git add charts/langbot/templates
git commit -m "feat(langbot): add Core Deployment and configurable Service"
```

---

## Task 7: Plugin runtime Deployment and Service

**Files:**
- Create: `charts/langbot/templates/deployment-plugin-runtime.yaml`
- Create: `charts/langbot/templates/svc-plugin-runtime.yaml`

- [ ] **Step 1: Create deployment-plugin-runtime.yaml**

`charts/langbot/templates/deployment-plugin-runtime.yaml`:

```gotemplate
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ include "langbot.fullname" . }}-plugin-runtime
  labels:
    {{- include "langbot.labels" . | nindent 4 }}
    app.kubernetes.io/component: plugin-runtime
spec:
  replicas: {{ .Values.pluginRuntime.replicaCount }}
  # Recreate: the runtime mounts two RWO PVCs and Core holds a single
  # control WebSocket to it. A RollingUpdate surge pod cannot re-attach the
  # same RWO volumes (and two rt processes must not share-write state), so
  # this hardens the upstream manifest (which leaves strategy unset).
  strategy:
    type: Recreate
  selector:
    matchLabels:
      {{- include "langbot.selectorLabels" . | nindent 6 }}
      app.kubernetes.io/component: plugin-runtime
  template:
    metadata:
      labels:
        {{- include "langbot.selectorLabels" . | nindent 8 }}
        app.kubernetes.io/component: plugin-runtime
    spec:
      {{- with .Values.podSecurityContext }}
      securityContext:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.imagePullSecrets }}
      imagePullSecrets:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      containers:
        - name: langbot-plugin-runtime
          image: {{ include "langbot.image" . | quote }}
          imagePullPolicy: {{ .Values.image.pullPolicy }}
          command: ["uv", "run", "--no-sync", "-m", "langbot_plugin.cli.__init__", "rt"]
          envFrom:
            - configMapRef:
                name: {{ include "langbot.configName" . }}
            - secretRef:
                name: {{ include "langbot.secretName" . }}
          {{- with .Values.pluginRuntime.extraEnv }}
          env:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          ports:
            - name: runtime
              containerPort: 5400
              protocol: TCP
          livenessProbe:
            httpGet:
              path: /healthz
              port: runtime
            initialDelaySeconds: 30
            periodSeconds: 10
            timeoutSeconds: 5
            failureThreshold: 3
          readinessProbe:
            httpGet:
              path: /healthz
              port: runtime
            initialDelaySeconds: 10
            periodSeconds: 5
            timeoutSeconds: 3
            failureThreshold: 3
          volumeMounts:
            - name: plugin-data
              mountPath: /app/data/plugins
            - name: plugin-runtime-state
              mountPath: /app/data/plugin-runtime
          {{- with .Values.pluginRuntime.resources }}
          resources:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with .Values.pluginRuntime.securityContext }}
          securityContext:
            {{- toYaml . | nindent 12 }}
          {{- end }}
      volumes:
        - name: plugin-data
          persistentVolumeClaim:
            claimName: {{ include "langbot.claimName" (dict "root" . "key" "pluginRuntimeData" "suffix" "plugin-runtime-data") }}
        - name: plugin-runtime-state
          persistentVolumeClaim:
            claimName: {{ include "langbot.claimName" (dict "root" . "key" "pluginRuntimeState" "suffix" "plugin-runtime-state") }}
      {{- with .Values.pluginRuntime.nodeSelector }}
      nodeSelector:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.pluginRuntime.tolerations }}
      tolerations:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.pluginRuntime.affinity }}
      affinity:
        {{- toYaml . | nindent 8 }}
      {{- end }}
```

- [ ] **Step 2: Create svc-plugin-runtime.yaml**

`charts/langbot/templates/svc-plugin-runtime.yaml`:

```gotemplate
apiVersion: v1
kind: Service
metadata:
  name: {{ include "langbot.fullname" . }}-plugin-runtime
  labels:
    {{- include "langbot.labels" . | nindent 4 }}
    app.kubernetes.io/component: plugin-runtime
spec:
  type: ClusterIP
  selector:
    {{- include "langbot.selectorLabels" . | nindent 4 }}
    app.kubernetes.io/component: plugin-runtime
  ports:
    - name: runtime
      port: 5400
      targetPort: runtime
      protocol: TCP
```

- [ ] **Step 3: Assert command, mounts and Service**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml | grep -E "langbot_plugin.cli|containerPort: 5400|port: 5400|mountPath: /app/data/plugins|mountPath: /app/data/plugin-runtime|claimName: langbot-plugin-runtime"
```

Expected: the `uv run ... rt` command, port 5400 in both Deployment and Service, both mount paths, and claims `langbot-plugin-runtime-data` / `langbot-plugin-runtime-state`.

- [ ] **Step 4: Schema-validate**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --kube-version 1.32.0 | kubeconform -kubernetes-version 1.32.0 -ignore-missing-schemas -summary
```

Expected: `0 <invalid>`.

- [ ] **Step 5: Singleton hardening (Task 7 review carry-forward)**

The plugin runtime is a singleton like Core: two RWO PVCs and one Core
control WebSocket. Two changes:

1. Add a fail-fast replica guard inside `langbot.validateValues` in
   `charts/langbot/templates/_helpers.tpl`, directly after the existing
   Core replica guard:

   ```gotemplate
   {{- if gt (int .Values.pluginRuntime.replicaCount) 1 -}}
   {{- $problems = concat $problems (list "pluginRuntime.replicaCount > 1 is not supported: the plugin runtime mounts two RWO PVCs and Core holds a single control WebSocket to it; scaling requires RWX storage and runtime-connection planning") -}}
   {{- end -}}
   ```

2. The `strategy: Recreate` block added in the Step 1 template above (with
   its rationale comment). Also update the `pluginRuntime` block in
   `charts/langbot/values.yaml` so the `replicaCount: 1` line carries the
   comment `# Must stay 1; > 1 fails validation (RWO PVCs, single control WS)`.

Verify:

```bash
# Multi-replica rejected with the runtime-specific message
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set pluginRuntime.replicaCount=2 > /tmp/lb-rt-rep.log 2>&1; grep -q "pluginRuntime.replicaCount > 1 is not supported" /tmp/lb-rt-rep.log && echo "PASS: runtime multi-replica rejected"
# Core guard still independent
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set core.replicaCount=2 > /tmp/lb-core-rep.log 2>&1; grep -q "core.replicaCount > 1 is not supported" /tmp/lb-core-rep.log && echo "PASS: core guard intact"
# Recreate present on the runtime Deployment
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --show-only templates/deployment-plugin-runtime.yaml | grep -A1 strategy
# Default single replica still renders all 10 resources
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml | grep -c "^kind:"
```

Expected: two PASS lines, `type: Recreate`, and resource count `10`.
Re-run lint and kubeconform (still 0 failures / Valid 10).

- [ ] **Step 6: Commit**

```bash
git add charts/langbot/templates charts/langbot/values.yaml
git commit -m "feat(langbot): add plugin runtime Deployment and Service"
```

---

## Task 8: Box sandbox Deployment and Service

**Files:**
- Create: `charts/langbot/templates/deployment-box.yaml`
- Create: `charts/langbot/templates/svc-box.yaml`

- [ ] **Step 1: Create deployment-box.yaml**

`charts/langbot/templates/deployment-box.yaml` (entire file behind `box.enabled`; the container mount path intentionally equals the node path — the upstream three-location path identity constraint):

```gotemplate
{{- if .Values.box.enabled }}
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ include "langbot.fullname" . }}-box
  labels:
    {{- include "langbot.labels" . | nindent 4 }}
    app.kubernetes.io/component: box
spec:
  replicas: 1
  # Recreate: hostPath singleton — two Box pods would share-write the node
  # boxRoot directory and dockerd state; there is no PVC to detach.
  strategy:
    type: Recreate
  selector:
    matchLabels:
      {{- include "langbot.selectorLabels" . | nindent 6 }}
      app.kubernetes.io/component: box
  template:
    metadata:
      labels:
        {{- include "langbot.selectorLabels" . | nindent 8 }}
        app.kubernetes.io/component: box
    spec:
      {{- with .Values.podSecurityContext }}
      securityContext:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.imagePullSecrets }}
      imagePullSecrets:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      containers:
        - name: langbot-box
          image: {{ include "langbot.image" . | quote }}
          imagePullPolicy: {{ .Values.image.pullPolicy }}
          command: ["uv", "run", "--no-sync", "-m", "langbot_plugin.cli.__init__", "box"]
          envFrom:
            - configMapRef:
                name: {{ include "langbot.configName" . }}
            - secretRef:
                name: {{ include "langbot.secretName" . }}
          env:
            # Box owns its workspaces under <boxRoot>/runtime; boxRoot is
            # identical on the node, in this container, and in sandboxes.
            - name: LANGBOT_BOX_DATA_DIR
              value: {{ printf "%s/runtime" .Values.box.hostPath.boxRoot | quote }}
            {{- with .Values.box.extraEnv }}
            {{- toYaml . | nindent 12 }}
            {{- end }}
          ports:
            - name: box-rpc
              containerPort: 5410
              protocol: TCP
          livenessProbe:
            httpGet:
              path: /healthz
              port: box-rpc
            initialDelaySeconds: 20
            periodSeconds: 10
            timeoutSeconds: 5
            failureThreshold: 3
          readinessProbe:
            httpGet:
              # /readyz stays 503 until the configured backend and all
              # strict managed-mode isolation guarantees are ready.
              path: /readyz
              port: box-rpc
            initialDelaySeconds: 10
            periodSeconds: 5
            timeoutSeconds: 3
            failureThreshold: 3
          volumeMounts:
            - name: box-root
              # Same value as the node hostPath — do not parametrize
              # independently, dockerd resolves it on the node filesystem.
              mountPath: {{ .Values.box.hostPath.boxRoot }}
            - name: docker-sock
              mountPath: {{ .Values.box.hostPath.dockerSocket }}
          {{- with .Values.box.resources }}
          resources:
            {{- toYaml . | nindent 12 }}
          {{- end }}
      volumes:
        - name: box-root
          hostPath:
            path: {{ .Values.box.hostPath.boxRoot }}
            type: DirectoryOrCreate
        - name: docker-sock
          hostPath:
            path: {{ .Values.box.hostPath.dockerSocket }}
            type: Socket
      {{- with .Values.box.nodeSelector }}
      nodeSelector:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.box.tolerations }}
      tolerations:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.box.affinity }}
      affinity:
        {{- toYaml . | nindent 8 }}
      {{- end }}
{{- end }}
```

- [ ] **Step 2: Create svc-box.yaml**

`charts/langbot/templates/svc-box.yaml`:

```gotemplate
{{- if .Values.box.enabled }}
apiVersion: v1
kind: Service
metadata:
  name: {{ include "langbot.fullname" . }}-box
  labels:
    {{- include "langbot.labels" . | nindent 4 }}
    app.kubernetes.io/component: box
spec:
  type: ClusterIP
  selector:
    {{- include "langbot.selectorLabels" . | nindent 4 }}
    app.kubernetes.io/component: box
  ports:
    - name: box-rpc
      port: 5410
      targetPort: box-rpc
      protocol: TCP
{{- end }}
```

- [ ] **Step 3: Assert Box renders with hostPaths and the right probes**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml | grep -E "langbot-box|hostPath|/app/data/box|docker.sock|DirectoryOrCreate|type: Socket|path: /readyz|LANGBOT_BOX_DATA_DIR"
```

Expected: Deployment + Service named `langbot-box`, `LANGBOT_BOX_DATA_DIR: "/app/data/box/runtime"`, hostPath `/app/data/box` with `DirectoryOrCreate`, hostPath `/var/run/docker.sock` with `type: Socket`, and readiness path `/readyz`.

- [ ] **Step 4: Assert the disabled branch removes every Box artifact**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set box.enabled=false | grep -cE "langbot-box|docker.sock|hostPath"
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set box.enabled=false | grep -c "kind: Deployment"
```

Expected: first prints `0`; second prints `2` (Core and plugin runtime remain).

- [ ] **Step 5: Assert tolerations reach the Box pod only**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set 'box.tolerations[0].key=sandbox' --set 'box.tolerations[0].operator=Exists' --set 'box.tolerations[0].effect=NoSchedule' | sed -n '/name: langbot-box/,/^---/p' | grep -A3 tolerations
```

Expected: a `tolerations:` block containing `key: sandbox`, `operator: Exists`, `effect: NoSchedule`.

- [ ] **Step 6: Schema-validate**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --kube-version 1.32.0 | kubeconform -kubernetes-version 1.32.0 -ignore-missing-schemas -summary
```

Expected: `0 <invalid>`.

- [ ] **Step 7: Commit**

```bash
git add charts/langbot/templates
git commit -m "feat(langbot): add optional Box sandbox Deployment and Service"
```

- [ ] **Step 8: Quality-review carry-forward (applied)**

Code-quality review found no Important issues. Two Minor items:

1. Accepted (commit `fe02dda`): the Box `strategy: Recreate` now carries the
   same rationale comment style as the sibling Deployments (see the Step 1
   snippet — hostPath singleton, shared-write/dockerd-state rationale).
2. Declined: a per-container `box.securityContext` knob. The docker.sock +
   hostPath mounts are already node-root-equivalent, so the knob adds surface
   without an isolation boundary; recorded as an explicit non-goal in the
   design spec. Pod-level `podSecurityContext` still covers Box.

---

## Task 9: Ingress

**Files:**
- Create: `charts/langbot/templates/ingress.yaml`

- [ ] **Step 1: Create ingress.yaml**

`charts/langbot/templates/ingress.yaml`:

```gotemplate
{{- if .Values.ingress.enabled }}
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: {{ include "langbot.fullname" . }}
  labels:
    {{- include "langbot.labels" . | nindent 4 }}
  {{- with .Values.ingress.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  ingressClassName: {{ .Values.ingress.className | quote }}
  {{- with .Values.ingress.tls }}
  tls:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  rules:
    {{- range .Values.ingress.hosts }}
    - host: {{ . | quote }}
      http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: {{ include "langbot.fullname" $ }}
                port:
                  number: 5300
    {{- end }}
{{- end }}
```

- [ ] **Step 2: Assert Ingress renders from CI values and is absent by default**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml | sed -n '/kind: Ingress/,/^---/p' | grep -E "ingressClassName|host:|number: 5300|pathType"
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set ingress.enabled=false | grep -c "kind: Ingress"
```

Expected: first shows `ingressClassName: "nginx"`, `host: "langbot.example.com"`, `pathType: Prefix`, `number: 5300`; second prints `0`.

- [ ] **Step 3: Assert TLS and annotations pass through**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml \
  --set 'ingress.tls[0].hosts[0]=langbot.example.com' \
  --set 'ingress.tls[0].secretName=langbot-tls' \
  --set 'ingress.annotations.cert-manager\.io/cluster-issuer=letsencrypt-prod' \
  | sed -n '/kind: Ingress/,/^---/p' | grep -E "cluster-issuer|secretName: langbot-tls|hosts:"
```

Expected: the cert-manager annotation, `secretName: langbot-tls`, and the TLS hosts list.

- [ ] **Step 4: Schema-validate**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --kube-version 1.32.0 | kubeconform -kubernetes-version 1.32.0 -ignore-missing-schemas -summary
```

Expected: `0 <invalid>`.

- [ ] **Step 5: Commit**

```bash
git add charts/langbot/templates
git commit -m "feat(langbot): add optional Ingress"
```

---

## Task 10: NOTES.txt

**Files:**
- Create: `charts/langbot/templates/NOTES.txt`

- [ ] **Step 1: Create NOTES.txt**

`charts/langbot/templates/NOTES.txt`:

```gotemplate
LangBot release {{ .Release.Name }} deployed in namespace {{ .Release.Namespace }}.

Web UI:
  kubectl port-forward -n {{ .Release.Namespace }} svc/{{ include "langbot.fullname" . }} 5300:5300
  # then open http://localhost:5300

Components:
  - Core (langbot):  5300 WebUI/webhooks{{- if .Values.service.webhookPorts }}, {{ .Values.service.webhookPorts | join ", " }} platform webhooks{{- end }}
  - Plugin runtime:  5400 control WebSocket
{{- if .Values.box.enabled }}
  - Box sandbox:     5410 RPC, hostPath {{ .Values.box.hostPath.boxRoot }} + {{ .Values.box.hostPath.dockerSocket }}

SECURITY: the Box runtime mounts the node Docker socket and effectively has
root on the node. Schedule it on a trusted/dedicated node pool via
box.nodeSelector and box.tolerations. Set box.enabled=false to remove the
socket/hostPath mounts and disable sandbox execution; for the e2b cloud
backend see the chart README.
{{- else }}
  - Box sandbox:     disabled; Core runs with BOX__ENABLED=false
{{- end }}

Control-plane tokens live in Secret {{ include "langbot.secretName" . }}.
{{- if not .Values.secrets.existingSecret }}
Rotate by editing secrets.* in values and running helm upgrade, or manage
the Secret out-of-band and set secrets.existingSecret.
{{- end }}
{{- if .Values.ingress.enabled }}

Ingress hosts: {{ .Values.ingress.hosts | join ", " }}
Point DNS at your ingress controller; configure TLS via ingress.tls.
{{- end }}
```

- [ ] **Step 2: Assert NOTES render in both Box modes**

Run:

```bash
helm install --dry-run langbot charts/langbot -f charts/langbot/ci/test-values.yaml --debug 2>/dev/null | sed -n '/^NOTES:/,$p' | grep -E "Box sandbox|SECURITY"
helm install --dry-run langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set box.enabled=false --debug 2>/dev/null | sed -n '/^NOTES:/,$p' | grep "Box sandbox"
```

Expected: first prints the Box hostPath line plus the `SECURITY:` block; second prints `Box sandbox: disabled; Core runs with BOX__ENABLED=false`.

- [ ] **Step 3: Commit**

```bash
git add charts/langbot/templates
git commit -m "feat(langbot): add post-install NOTES"
```

- [ ] **Step 4: Quality-review carry-forward (applied)**

Code-quality review required two accuracy fixes (verified against the
upstream Sandbox Configuration docs,
https://langbot.app/docs/en/usage/sandbox/config):

1. Important — the original e2b sentence was mechanically impossible in this
   chart: there is no `box.backend` value, `box.extraEnv` lands only on the
   Box Deployment which `box.enabled=false` removes (so the key would be
   silently dropped), and upstream states `BOX__*` must not be set on the
   Box service — all `box.*` settings are Core-owned and travel over INIT
   RPC. Replaced with: node-pool mitigation, an accurate `box.enabled=false`
   statement (mounts removed, sandbox execution disabled), and a pointer to
   the README for the e2b path. The full corrected mechanics live in the
   Task 11 README "Box security model" section.
2. Minor — the Core line hardcoded the default webhook span `2280-2290`
   even though `service.webhookPorts` is user-overridable; now renders the
   actual list via `{{ .Values.service.webhookPorts | join ", " }}`.
3. Follow-up polish — an empty/null `service.webhookPorts` (valid config)
   left a doubled space and a dangling "platform webhooks" clause; the
   clause is now wrapped in `{{- if .Values.service.webhookPorts }}...{{-
   end }}` so an empty list renders just `5300 WebUI/webhooks`.

---

## Task 11: README and full verification matrix

**Files:**
- Create: `charts/langbot/README.md`

- [ ] **Step 1: Create README.md**

`charts/langbot/README.md`:

````markdown
# LangBot Helm chart

[LangBot](https://langbot.app) is an open-source AI chatbot and agent
platform connecting messaging platforms, large language models, knowledge
bases and plugins. This chart packages the upstream
[`docker/kubernetes.yaml`](https://github.com/langbot-app/LangBot/blob/master/docker/kubernetes.yaml)
manifest for Kubernetes, following the same architecture:

| Component | Kind | Ports | Storage |
|---|---|---|---|
| Core (`langbot`) | Deployment, `Recreate` | 5300, 2280–2290 | PVCs → `/app/data`, `/app/plugins` |
| Plugin runtime | Deployment, `Recreate` | 5400 | PVCs → `/app/data/plugins`, `/app/data/plugin-runtime` |
| Box sandbox (optional) | Deployment, `Recreate` | 5410 | hostPath `/app/data/box` + node Docker socket |

All three run the same image `rockchin/langbot:<tag>` with different
entrypoint commands: Core uses the image's default entrypoint, while the
plugin runtime and the Box sandbox override it. The chart requires
Kubernetes >= 1.27.

## Prerequisites

- Helm 3.
- A default StorageClass, or set `persistence.*.storageClass` /
  `persistence.*.existingClaim`.
- For Box: a node running Docker (or a compatible socket at the configured
  path).

## Install

Commands below assume your working directory is `charts/langbot/` (they use
`.` as the chart path; from the repo root, replace `.` with `charts/langbot`).

1. Generate the control-plane tokens:

   ```bash
   RT_TOKEN=$(openssl rand -hex 32)
   BOX_TOKEN=$(openssl rand -hex 32)
   ```

2. Install with the Box sandbox enabled (default):

   ```bash
   helm install langbot . \
     --set secrets.pluginRuntimeControlToken="$RT_TOKEN" \
     --set secrets.boxControlToken="$BOX_TOKEN"
   ```

   The chart stores both tokens in a Secret named `langbot-control` (rendered
   as `<fullname>-control`); inspect it with `kubectl get secret langbot-control`.

3. Open the Web UI:

   ```bash
   kubectl port-forward svc/langbot 5300:5300
   # http://localhost:5300
   ```

   `svc/langbot` matches the release name `langbot` used above. With a different
   release name the Service is named from that release (e.g. release `mybot`
   renders `mybot-langbot`); the post-install NOTES.txt always prints the exact
   port-forward command and namespace.

### Without the sandbox

```bash
helm install langbot . \
  --set secrets.pluginRuntimeControlToken="$RT_TOKEN" \
  --set box.enabled=false
```

This removes the Box Deployment, Service and both hostPath mounts, and
renders Core with `BOX__ENABLED=false`. The Box token is not required.

### Using an existing Secret

Create a Secret whose keys use the chart's env-var key names (not the
upstream manifest's two-secret/`token` shape):

```bash
kubectl create secret generic my-langbot-secrets \
  --from-literal=LANGBOT_PLUGIN_RUNTIME_CONTROL_TOKEN="$RT_TOKEN" \
  --from-literal=LANGBOT_BOX_CONTROL_TOKEN="$BOX_TOKEN"
```

Omit the box key when running with `box.enabled=false`. Then:

```bash
helm install langbot . --set secrets.existingSecret=my-langbot-secrets
```

Token validation is skipped; the external Secret owner is responsible for
the keys.

## Box security model

The official image ships the Docker CLI but no daemon. Box creates sandbox
containers through the node's `/var/run/docker.sock`, which gives the
sandbox **effective root on the node**. Additionally the Box workspace
must be the same absolute path on the node, in the Box container and in
every spawned sandbox — that is why it is a `hostPath`
(`box.hostPath.boxRoot`, default `/app/data/box`), not a PVC.

Mitigations:

- Schedule Box on a dedicated, tainted node pool with
  `box.nodeSelector` / `box.tolerations`.
- For stronger isolation, use the `e2b` cloud sandbox backend. All `box.*`
  sandbox settings are owned by Core and pushed to Box over its INIT RPC —
  the Box Runtime does not read sandbox `BOX__*` settings (the
  `BOX__RUNTIME__ENDPOINT` it also receives through the shared ConfigMap is
  chart-injected connection config consumed by Core) — so the e2b
  configuration belongs on Core via `core.extraEnv`, while Box stays enabled
  (the Box Runtime performs execution against the E2B cloud):

  ```yaml
  core:
    extraEnv:
      - name: BOX__BACKEND
        value: e2b
      - name: BOX__E2B__API_KEY
        valueFrom:
          secretKeyRef:
            name: my-e2b-secret
            key: E2B_API_KEY
  ```

  With e2b the node Docker daemon is never used for sandboxes. Chart
  limitation: v0.1.0 still mounts `docker.sock` and the hostPath on the Box
  pod whenever `box.enabled=true` — there is no socket-free Box mode yet, so
  the only way to remove those mounts in this version is `box.enabled=false`,
  which removes the Box workload and disables sandbox execution entirely
  (Core runs `BOX__ENABLED=false`). See the upstream
  [Sandbox Configuration](https://langbot.app/docs/en/usage/sandbox/config)
  docs.

## Variant images (Milvus, SeekDB, Valkey Search)

The default image ships Chroma, Qdrant and pgvector. Set a suffixed tag
for the other vector backends:

```bash
helm upgrade langbot . --set image.tag=v4.12.0-milvus
```

A suffix tag applies to all three workloads (Core, plugin runtime and
Box), because the chart uses one shared image reference and upstream
publishes the suffixed images from the same Dockerfile with the extra
backend dependencies added.

## Service and webhook ports

The Core Service exposes 5300 plus the webhook range 2280–2290 (12 ports
by default). `service.type` accepts `ClusterIP`, `NodePort` or
`LoadBalancer`; with NodePort, map explicit node ports via
`service.nodePorts`. Render-time validation rejects invalid types,
duplicate or out-of-range webhook ports, and NodePort values outside
30000–32767. Kubernetes itself imposes no Service port-count cap, but
cloud LoadBalancer providers apply their own (typically higher) limits —
trim `service.webhookPorts` if your provider rejects the default set.

## Ingress

```yaml
ingress:
  enabled: true
  className: nginx
  hosts:
    - langbot.example.com
  tls:
    - hosts: [langbot.example.com]
      secretName: langbot-tls
```

The Ingress routes `/` to the Core Service on port 5300. Enabling it
without hosts fails at render time.

## Values

The table covers the most commonly tuned keys. Every key has an inline
comment in [`values.yaml`](values.yaml), which is the complete reference.

| Key | Default | Description |
|---|---|---|
| `image.repository` | `rockchin/langbot` | Image shared by all components |
| `image.tag` | `""` → appVersion | Pinned tag; suffixes select variant images |
| `image.pullPolicy` | `IfNotPresent` | Container image pull policy |
| `config.timezone` | `Asia/Shanghai` | `TZ` for every container |
| `config.blockingExecutor.*` | `8 / 128 / 4` | Blocking-work admission budgets |
| `config.skillsRoot` | `/app/data/skills` | `SKILLS__ROOT` on Core |
| `config.boxDockerCpuLimitEnabled` | `"true"` | `BOX__DOCKER__CPU_LIMIT_ENABLED` |
| `secrets.existingSecret` | `""` | External Secret name; skips chart Secret and validation |
| `secrets.pluginRuntimeControlToken` | `""` | Required, 64 lowercase hex chars |
| `secrets.boxControlToken` | `""` | Required when `box.enabled=true` |
| `box.enabled` | `true` | Deploy the Box sandbox |
| `box.hostPath.boxRoot` | `/app/data/box` | Node/container/sandbox shared path |
| `box.hostPath.dockerSocket` | `/var/run/docker.sock` | Container runtime socket |
| `box.resources` | 100m/256Mi–1000m/1Gi | Box compute resources |
| `box.nodeSelector/tolerations/affinity` | `{}` / `[]` | Sandbox node-pool scheduling |
| `persistence.*.existingClaim` | `""` | Reuse a PVC instead of creating one |
| `persistence.*.storageClass` | `""` | Cluster default when empty |
| `persistence.*.size` | 10Gi / 3× 5Gi | PVC sizes |
| `core.replicaCount` | `1` | Must stay 1; multi-Core HA is unsupported upstream |
| `core.resources` | 500m/1Gi–2000m/4Gi | Core compute resources |
| `pluginRuntime.replicaCount` | `1` | Must stay 1; RWO PVCs and a single control WebSocket |
| `pluginRuntime.resources` | 250m/512Mi–1000m/2Gi | Runtime compute resources |
| `podSecurityContext` | `{}` | Applied to all three pods |
| `core.extraEnv` / `pluginRuntime.extraEnv` / `box.extraEnv` | `[]` | Extra env vars appended to that workload's container |
| `service.type` | `ClusterIP` | ClusterIP / NodePort / LoadBalancer |
| `service.webhookPorts` | 2280–2290 | Service webhook ports |
| `service.nodePorts` | `{}` | Explicit NodePort numbers (`"5300": 30300`) |
| `ingress.enabled` | `false` | Create an Ingress |
| `ingress.hosts` | `[]` | Required when Ingress is enabled |
| `ingress.tls` | `[]` | TLS blocks passed through verbatim |

## Uninstall

```bash
helm uninstall langbot
```

PVCs and the Box hostPath data are not removed by uninstall; delete them
explicitly when the data is no longer needed.
````

- [ ] **Step 2: Run the exact CI lint step**

Run:

```bash
helm lint charts/langbot
```

Expected: `1 chart(s) linted, 0 chart(s) failed` with no warnings (helm lint auto-loads `ci/test-values.yaml`).

- [ ] **Step 3: Run the exact CI render + kubeconform step**

Run:

```bash
helm template --kube-version 1.32.0 langbot-ci charts/langbot -f charts/langbot/ci/test-values.yaml | kubeconform -kubernetes-version 1.32.0 -ignore-missing-schemas -summary
```

Expected: summary ending with `0 <invalid>`, and 13 valid resources (1 ConfigMap, 1 Secret, 4 PVCs, 3 Deployments, 3 Services, 1 Ingress).

- [ ] **Step 4: Run the Box-disabled render matrix**

Run:

```bash
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set box.enabled=false --kube-version 1.32.0 | kubeconform -kubernetes-version 1.32.0 -ignore-missing-schemas -summary
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set box.enabled=false | grep -cE "^kind:"
```

Expected: `0 <invalid>`, then `11` — ConfigMap 1, Secret 1, PVCs 4, Deployments 2, Services 2, Ingress 1 (CI values keep Ingress enabled; only Box resources are gone).

- [ ] **Step 5: Re-run the full negative-validation matrix**

Run:

```bash
helm template langbot charts/langbot > /tmp/m1.log 2>&1; grep -q "pluginRuntimeControlToken is required" /tmp/m1.log && echo "PASS missing-tokens"
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set secrets.existingSecret= --set secrets.pluginRuntimeControlToken=CHANGE-ME > /tmp/m2.log 2>&1; grep -q "placeholder" /tmp/m2.log && echo "PASS placeholder"
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set core.replicaCount=2 > /tmp/m3.log 2>&1; grep -q "replicaCount > 1" /tmp/m3.log && echo "PASS replicas"
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set ingress.hosts=null > /tmp/m4.log 2>&1; grep -q "ingress.hosts is empty" /tmp/m4.log && echo "PASS no-hosts"
helm template langbot charts/langbot -f charts/langbot/ci/test-values.yaml --set box.enabled=false --set secrets.boxControlToken= > /tmp/m5.log 2>&1; echo "exit=$?"
```

Expected: four `PASS` lines, and the final command exits 0 (Box token is irrelevant while Box is disabled; the plugin token from CI values remains valid).

- [ ] **Step 6: Verify the landing-page drift check is unaffected**

Run:

```bash
python scripts/generate_index_html.py --check
```

Expected: exit 0 (the new chart adds no packaged `.tgz`, so `index.html` is unchanged; the release workflow packages on merge).

- [ ] **Step 7: Commit**

```bash
git add charts/langbot/README.md
git commit -m "docs(langbot): add chart README with security and values reference"
```

- [ ] **Step 8: Quality-review carry-forward (applied)**

The quality review returned APPROVED with six Minor doc findings, all
accepted and applied in a follow-up README commit:

1. State the `charts/langbot/` working-directory assumption up front (all
   commands use `.` as the chart path).
2. Clarify that `svc/langbot` follows the release name; NOTES.txt always
   prints the exact port-forward command.
3. Narrow "the Box container does not read `BOX__*`" to sandbox settings —
   the shared ConfigMap still injects `BOX__RUNTIME__ENDPOINT` (Core's
   connection config) into every pod's environment.
4. State the Values table is a curated subset with `values.yaml` as the
   complete reference, and add the three `*.extraEnv` rows (the e2b workflow
   depends on `core.extraEnv`).
5. Name the chart-managed Secret (`<fullname>-control`, e.g.
   `langbot-control`) in the Install section.
6. Precision: Core uses the image default entrypoint; only the plugin
   runtime and Box override the command.

---

## Self-review notes (already applied)

- Every spec section maps to a task: decisions 1–6 → Tasks 4/6/7/8 (Box toggle, tokens, image fallback, replica guard, no Namespace, no subcharts); values structure → Task 2; all 13 templates → Tasks 3–10; verification matrix → Task 11.
- Helper names used consistently: `langbot.fullname`, `langbot.image`, `langbot.configName`, `langbot.secretName`, `langbot.claimName` (dict call with `root`), `langbot.isHex64`, `langbot.hasPlaceholder`, `langbot.validateValues`.
- Service names referenced by the ConfigMap (`<fullname>-plugin-runtime`, `<fullname>-box`) match the Service templates exactly.
- The Task 11 Step 4 expected count is 11 resources with Box off and Ingress on; the CI-values full render is 13 resources.

---

## Final whole-chart review carry-forward (applied)

A holistic cross-cutting review (all 11 tasks complete) returned APPROVED with
no Important findings and one Minor, fixed before merge because chart version
`0.1.0` is packaged only once. The follow-up surfaced a second edge of the
same input-validation class, so two commits harden `service.nodePorts`:

- Null `service.nodePorts` under `service.type=NodePort` crashed
  `svc-core.yaml` with an opaque Go type error (the validation `range`
  tolerates nil and passed, then the Service template dereferenced it).
  Coalesce nil to an empty map at both `get` call sites with `| default dict`,
  so null behaves like the documented empty map `{}` (Kubernetes
  auto-allocates node ports).
- A non-map `nodePorts` (a list or scalar) could still slip past the per-entry
  range — a list of otherwise-valid integers such as `[30300]` produced no
  validation problem and then panicked in the Service template. Added a
  structural guard in `langbot.validateValues`: under NodePort, a non-nil,
  non-map `nodePorts` fails fast with "must be a map of Service port names to
  node ports (e.g. \"5300\": 30300), not a list or scalar", and the entry-level
  range is now wrapped in `kindIs "map"` so non-maps never reach it. The two
  NodePort `printf` message keys use `%v` (not `%s`) so range keys never render
  a `%!s(...)` artifact. ClusterIP is unaffected — the whole block is gated by
  `langbot.isNodePort`.

Informational, intentionally unchanged: `--set ingress.hosts={}` parses to
`[""]` (Helm strvals quirk; `=null` correctly fails), and at the 48-char
fullname ceiling the longest PVC names reach ~69 chars — valid because PVC
names are DNS subdomains (253 limit) referenced by exact claimName, not DNS
labels; the 48-char guard is correctly scoped to Service labels (63 limit).
