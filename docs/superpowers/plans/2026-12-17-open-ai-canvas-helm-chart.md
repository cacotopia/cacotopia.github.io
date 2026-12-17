# Open AI Canvas Helm Chart Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a production-oriented `open-ai-canvas` Helm chart with web, backend, agent, schema migrations, persistent data, and optional PostgreSQL/Redis subcharts.

**Architecture:** Separate Deployments expose only Nginx web publicly. A content-hash-named migration Job with a database-readiness init container and a backend verification init container manage PostgreSQL schema state; the backend gets frontend assets through a Pod-local `emptyDir` and reaches the agent bridge through its Pod IP. Optional Bitnami dependencies are enabled by default and can be replaced by external connection URLs.

**Tech Stack:** Helm 3 templates, Kubernetes 1.27+ APIs, GHCR Open AI Canvas `1.9.2` images, Bitnami PostgreSQL 16.7.27 / Redis 20.13.4, kubeconform.

**Design reference:** `docs/superpowers/specs/2026-12-17-open-ai-canvas-helm-chart-design.md`

---

## File structure

- `charts/open-ai-canvas/Chart.yaml` — chart metadata and conditional database dependencies.
- `charts/open-ai-canvas/Chart.lock` — resolved dependency versions; generated, not hand-written.
- `charts/open-ai-canvas/values.yaml` — complete public values and defaults.
- `charts/open-ai-canvas/ci/test-values.yaml` — renderable CI configuration with dummy credentials.
- `charts/open-ai-canvas/.helmignore` — packaging exclusions.
- `charts/open-ai-canvas/templates/_helpers.tpl` — names, images, URLs, labels, Secret references, scheduling, and integer predicates.
- `charts/open-ai-canvas/templates/validate.yaml` and `_helpers.tpl` validation block — fail-fast values checks.
- `charts/open-ai-canvas/templates/configmap.yaml` — non-sensitive backend settings.
- `charts/open-ai-canvas/templates/secret.yaml` — generated database URLs and agent token.
- `charts/open-ai-canvas/templates/serviceaccount.yaml` — dedicated ServiceAccount.
- `charts/open-ai-canvas/templates/pvc.yaml` — backend data claim.
- `charts/open-ai-canvas/templates/web-deployment.yaml`, `web-service.yaml` — Nginx publication and proxy adaptation.
- `charts/open-ai-canvas/templates/backend-deployment.yaml`, `backend-service.yaml` — backend plus asset-copy and migration-wait init containers.
- `charts/open-ai-canvas/templates/agent-deployment.yaml`, `agent-service.yaml` — remote Node runtime.
- `charts/open-ai-canvas/templates/migrate-job.yaml` — content-hash-named schema migration with database readiness wait.
- `charts/open-ai-canvas/templates/ingress.yaml`, `NOTES.txt` — optional external exposure and install guidance.
- `charts/open-ai-canvas/README.md` — operations and values documentation.
- `index.html` and generated landing-page assets — only if `scripts/generate_index_html.py` changes them for the new chart.

Work on branch `feat/open-ai-canvas-chart`. The untracked `.mirasim/` directory predates this work: never add, modify, or delete it.

---

### Task 1: Chart metadata, values, dependencies, and CI values

**Files:**
- Create: `charts/open-ai-canvas/Chart.yaml`
- Create: `charts/open-ai-canvas/.helmignore`
- Create: `charts/open-ai-canvas/values.yaml`
- Create: `charts/open-ai-canvas/ci/test-values.yaml`
- Generate: `charts/open-ai-canvas/Chart.lock`

- [ ] **Step 1: Confirm the branch and create the chart directories**

Run:

```bash
git branch --show-current
mkdir -p charts/open-ai-canvas/templates charts/open-ai-canvas/ci
```

Expected: branch output is `feat/open-ai-canvas-chart`. If it is not, stop and switch to that branch before continuing.

- [ ] **Step 2: Write Chart.yaml**

Create `charts/open-ai-canvas/Chart.yaml` with exactly:

```yaml
apiVersion: v2
name: open-ai-canvas
description: Open AI Canvas (影策) AI film and short-drama creation platform
type: application
version: 0.1.0
# Upstream Git tag v1.9.2 publishes image tag 1.9.2 (without the leading v).
appVersion: "1.9.2"
kubeVersion: ">=1.27-0"
home: https://github.com/ddcat-ai/open-ai-canvas
sources:
  - https://github.com/ddcat-ai/open-ai-canvas
maintainers:
  - name: cacotopia
    url: https://github.com/cacotopia
keywords:
  - open-ai-canvas
  - yingce
  - ai-video
  - generative-ai
dependencies:
  - name: postgresql
    version: 16.7.27
    repository: https://charts.bitnami.com/bitnami
    condition: postgresql.enabled
  - name: redis
    version: 20.13.4
    repository: https://charts.bitnami.com/bitnami
    condition: redis.enabled
```

- [ ] **Step 3: Write .helmignore**

Create `charts/open-ai-canvas/.helmignore` with:

```gitignore
.DS_Store
.git/
.gitignore
.bzr/
.bzrignore
.hg/
.hgignore
.svn/
*.swp
*.bak
*.tmp
*.orig
*~
.project
.idea/
*.tmproj
.vscode/
```

- [ ] **Step 4: Write the complete values file**

Create `charts/open-ai-canvas/values.yaml` with:

```yaml
# =============================================================================
# Open AI Canvas Helm Chart
# Minimum quick start: set postgresql.auth.password, redis.auth.password and
# secrets.agentToken. See README.md for external services and public ingress.
# =============================================================================

nameOverride: ""
fullnameOverride: ""
imagePullSecrets: []

images:
  pullPolicy: IfNotPresent
  web:
    repository: ghcr.io/ddcat-ai/open-ai-canvas-web
    # Empty falls back to Chart.yaml appVersion.
    tag: ""
  backend:
    repository: ghcr.io/ddcat-ai/open-ai-canvas-backend
    tag: ""
  agent:
    repository: ghcr.io/ddcat-ai/open-ai-canvas-yingce-agent
    tag: ""

serviceAccount:
  create: true
  name: ""
  annotations: {}

config:
  # Public origin, for example https://canvas.example.com. Empty means the
  # upstream default; local signed media URLs require this in deployments.
  publicBaseURL: ""
  # Comma-separated explicit origins. Do not use "*" with production credentials.
  corsOrigins: "http://localhost:3000"
  registrationEnabled: false
  allowPrivateUpstreams: false
  # Exact hostnames only; no scheme, port, or path.
  allowedPrivateUpstreamHosts: ""
  mcpAllowedPrivateHosts: ""
  providerPluginsEnabled: false
  whisperBaseURL: ""
  ffmpegPath: ""
  workerConcurrency: 3
  channelConcurrency: 3
  shutdownTimeout: "10m"
  logLevel: "info"
  logFormat: "text"

secrets:
  # When set, no chart-managed Secret is created. It must contain DATABASE_URL
  # and REDIS_URL, plus YINGCE_AGENT_TOKEN when an agent is configured.
  existingSecret: ""
  # Used only with the corresponding bundled subchart disabled.
  databaseUrl: ""
  redisUrl: ""
  # Required when agent.enabled=true or agent.externalURL is non-empty.
  # Upstream requires at least 32 characters; use openssl rand -hex 32.
  agentToken: ""

postgresql:
  enabled: true
  # Empty derives the host from subchart nameOverride/fullnameOverride.
  # Set it explicitly to use another Service hostname.
  host: ""
  architecture: standalone
  auth:
    database: open_ai_canvas
    username: open_ai_canvas
    password: ""
  primary:
    persistence:
      enabled: true
      size: 8Gi
    service:
      ports:
        postgresql: 5432

redis:
  enabled: true
  # Empty derives the master host from subchart nameOverride/fullnameOverride.
  # Set it explicitly to use another Service hostname.
  host: ""
  architecture: standalone
  auth:
    password: ""
  # Match upstream durability: AOF enabled and RDB disabled.
  commonConfiguration: |
    appendonly yes
    save ""
  master:
    persistence:
      enabled: true
      size: 8Gi
    service:
      ports:
        redis: 6379

persistence:
  data:
    # false uses an ephemeral emptyDir, suitable only for testing.
    enabled: true
    existingClaim: ""
    storageClass: ""
    accessMode: ReadWriteOnce
    size: 10Gi

migrate:
  backoffLimit: 3
  activeDeadlineSeconds: 1800
  # null disables Kubernetes TTL cleanup; the current Job remains inspectable
  # until deleted, TTL-cleaned, or removed by a later upgrade/uninstall.
  ttlSecondsAfterFinished: null
  resources:
    requests:
      cpu: 100m
      memory: 256Mi
    limits:
      cpu: "1"
      memory: 1Gi

web:
  replicaCount: 1
  service:
    type: ClusterIP
    # Only used with type=NodePort. null lets Kubernetes allocate a port.
    nodePort: null
    annotations: {}
  resources:
    requests:
      cpu: 50m
      memory: 64Mi
    limits:
      cpu: 500m
      memory: 256Mi
  extraEnv: []

backend:
  # Must remain 1: local /data writes and the Pod-specific agent bridge.
  replicaCount: 1
  # Keep at least 10 seconds above config.shutdownTimeout.
  terminationGracePeriodSeconds: 660
  resources:
    requests:
      cpu: 250m
      memory: 512Mi
    limits:
      cpu: "2"
      memory: 4Gi
  # extraEnv entries are appended after managed variables and can override
  # them. Use extraEnvFrom for OIDC/object-storage credentials from Secrets.
  extraEnv: []
  extraEnvFrom: []

agent:
  enabled: true
  replicaCount: 1
  # Used only when enabled=false. Empty selects the backend embedded runtime;
  # a URL selects an external agent. External agents need Pod-IP bridge access.
  externalURL: ""
  # Empty advertises status.podIP through $(POD_IP).
  bridgeHost: ""
  maxSessions: 8
  sessionCap: 8
  nodeMemoryMB: 512
  maxQueue: 64
  queueTimeoutSeconds: 60
  bodyTimeoutSeconds: 30
  killGraceSeconds: 5
  orphanTTLSeconds: 86400
  tmpfs:
    sizeLimit: 512Mi
  resources:
    requests:
      cpu: 250m
      memory: 512Mi
    limits:
      cpu: "2"
      memory: 4Gi
  extraEnv: []

# Global scheduling applied to all application and migration Pods.
nodeSelector: {}
tolerations: []
affinity: {}

ingress:
  enabled: false
  className: "nginx"
  annotations: {}
  # Required when enabled, for example:
  # - host: canvas.example.com is NOT supported; use plain hostnames:
  # hosts:
  #   - canvas.example.com
  hosts: []
  tls: []
```

- [ ] **Step 5: Write CI values**

Create `charts/open-ai-canvas/ci/test-values.yaml` with:

```yaml
# Dummy values used only for rendering and schema validation.
postgresql:
  auth:
    password: "ci-postgres-password"

redis:
  auth:
    password: "ci-redis-password"

secrets:
  agentToken: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

config:
  publicBaseURL: "https://canvas.ci.example.com"
  corsOrigins: "https://canvas.ci.example.com"

web:
  service:
    type: NodePort
    nodePort: 30080

ingress:
  enabled: true
  className: nginx
  hosts:
    - canvas.ci.example.com
  tls:
    - hosts:
        - canvas.ci.example.com
      secretName: canvas-ci-tls
```

- [ ] **Step 6: Resolve dependencies and lint the scaffold**

Run:

```bash
helm dependency update charts/open-ai-canvas
helm lint charts/open-ai-canvas
```

Expected: dependency update downloads PostgreSQL 16.7.27 and Redis 20.13.4, writes `Chart.lock`, and Helm reports `0 chart(s) failed`. Lint may report no templates; that is acceptable for this intermediate commit.

- [ ] **Step 7: Commit the scaffold**

Run:

```bash
git add charts/open-ai-canvas/Chart.yaml charts/open-ai-canvas/Chart.lock \
  charts/open-ai-canvas/.helmignore charts/open-ai-canvas/values.yaml \
  charts/open-ai-canvas/ci/test-values.yaml
git commit -m "feat(open-ai-canvas): add chart scaffold and dependencies"
```

---

### Task 2: Helpers, validation, ConfigMap, and Secret

**Files:**
- Create: `charts/open-ai-canvas/templates/_helpers.tpl`
- Create: `charts/open-ai-canvas/templates/validate.yaml`
- Create: `charts/open-ai-canvas/templates/configmap.yaml`
- Create: `charts/open-ai-canvas/templates/secret.yaml`

**Quality-review amendment:** the implemented validation also independently checks `oac.name` and release-name label validity; guards all nested parent maps; requires database URL hosts and absolute HTTP(S) external agent URLs; applies the `ReadOnlyMany` restriction only to a chart-created PVC; and rejects bundled auth/topology/global-override combinations whose actual connection details cannot be inferred while the chart generates the URL. Those database-mode guards do not apply when `secrets.existingSecret` supplies the complete connection URL. See design section 5, rules 1–15, for the authoritative final behavior. The original code block below remains the baseline implementation; follow-up commits `fix(open-ai-canvas): harden config validation against unsupported modes` and `fix(open-ai-canvas): close remaining subchart auth and TLS validation gaps` contain the complete amendment.

- [ ] **Step 1: Prove missing credentials currently pass**

Run:

```bash
helm template oac-test charts/open-ai-canvas \
  --set postgresql.enabled=false \
  --set redis.enabled=false >/dev/null
```

Expected at this intermediate point: rendering succeeds because validation and external URL handling do not exist yet. The next steps add fail-fast behavior.

- [ ] **Step 2: Write the complete helpers file**

Create `charts/open-ai-canvas/templates/_helpers.tpl` with:

```gotemplate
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
```

- [ ] **Step 3: Add the validation entrypoint**

Create `charts/open-ai-canvas/templates/validate.yaml` with:

```gotemplate
{{- include "oac.validateValues" . -}}
```

- [ ] **Step 4: Write the non-sensitive ConfigMap**

Create `charts/open-ai-canvas/templates/configmap.yaml` with:

```yaml
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ include "oac.fullname" . }}-config
  labels:
    {{- include "oac.labels" . | nindent 4 }}
data:
  CANVAS_REGISTRATION_ENABLED: {{ .Values.config.registrationEnabled | quote }}
  CANVAS_ALLOW_PRIVATE_UPSTREAMS: {{ .Values.config.allowPrivateUpstreams | quote }}
  CANVAS_ALLOWED_PRIVATE_UPSTREAM_HOSTS: {{ .Values.config.allowedPrivateUpstreamHosts | quote }}
  CANVAS_MCP_ALLOWED_PRIVATE_HOSTS: {{ .Values.config.mcpAllowedPrivateHosts | quote }}
  CANVAS_CORS_ORIGINS: {{ .Values.config.corsOrigins | quote }}
  {{- with .Values.config.publicBaseURL }}
  CANVAS_PUBLIC_BASE_URL: {{ . | quote }}
  {{- end }}
  ENABLE_PROVIDER_PLUGINS: {{ .Values.config.providerPluginsEnabled | quote }}
  {{- with .Values.config.whisperBaseURL }}
  CANVAS_WHISPER_BASE_URL: {{ . | quote }}
  {{- end }}
  {{- with .Values.config.ffmpegPath }}
  CANVAS_FFMPEG_PATH: {{ . | quote }}
  {{- end }}
  CANVAS_WORKER_CONCURRENCY: {{ .Values.config.workerConcurrency | quote }}
  CANVAS_CHANNEL_CONCURRENCY: {{ .Values.config.channelConcurrency | quote }}
  CANVAS_SHUTDOWN_TIMEOUT: {{ .Values.config.shutdownTimeout | quote }}
  CANVAS_LOG_LEVEL: {{ .Values.config.logLevel | quote }}
  CANVAS_LOG_FORMAT: {{ .Values.config.logFormat | quote }}
```

- [ ] **Step 5: Write the Secret template**

Create `charts/open-ai-canvas/templates/secret.yaml` with:

```gotemplate
{{- if not .Values.secrets.existingSecret }}
apiVersion: v1
kind: Secret
metadata:
  name: {{ include "oac.secretName" . }}
  labels:
    {{- include "oac.labels" . | nindent 4 }}
type: Opaque
stringData:
  DATABASE_URL: {{ include "oac.databaseUrl" . | quote }}
  REDIS_URL: {{ include "oac.redisUrl" . | quote }}
  {{- if include "oac.agentConfigured" . }}
  YINGCE_AGENT_TOKEN: {{ .Values.secrets.agentToken | quote }}
  {{- end }}
{{- end }}
```

- [ ] **Step 6: Render and test validation**

Run:

```bash
helm template oac-test charts/open-ai-canvas \
  --set postgresql.enabled=false \
  --set redis.enabled=false >oac-negative.yaml 2>&1; \
  test $? -ne 0 || { echo 'expected validation failure'; exit 1; }; \
  grep -q 'secrets.databaseUrl is required' oac-negative.yaml && \
  grep -q 'secrets.redisUrl is required' oac-negative.yaml && \
  grep -q 'secrets.agentToken is required' oac-negative.yaml; \
  rc=$?; rm -f oac-negative.yaml; exit $rc
```

Expected: the command exits successfully after finding all three errors.

Then render valid bundled configuration:

```bash
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --show-only templates/configmap.yaml \
  --show-only templates/secret.yaml >/dev/null
```

Expected: rendering succeeds even though workload templates do not exist yet.

- [ ] **Step 7: Verify URL escaping and Secret placement**

Run from the repository root using Windows-safe absolute Python arguments:

```bash
helm template oac-test charts/open-ai-canvas \
  --set postgresql.auth.username='canvas user' \
  --set postgresql.auth.password='p@ss w/rd+1' \
  --set postgresql.auth.database='open canvas' \
  --set redis.auth.password='redis p@ss' \
  --set secrets.agentToken='0123456789abcdef0123456789abcdef' \
  --show-only templates/secret.yaml >oac-secret.yaml
python -I -c "import sys,yaml,urllib.parse; d=yaml.safe_load(open(sys.argv[1],encoding='utf-8')); db=urllib.parse.urlparse(d['stringData']['DATABASE_URL']); rd=urllib.parse.urlparse(d['stringData']['REDIS_URL']); assert urllib.parse.unquote(db.username)=='canvas user'; assert urllib.parse.unquote(db.password)=='p@ss w/rd+1'; assert urllib.parse.unquote(db.path.lstrip('/'))=='open canvas'; assert urllib.parse.unquote(rd.password)=='redis p@ss'; print('URL escaping OK')" "$(pwd -W)/oac-secret.yaml"
rm -f oac-secret.yaml
```

Expected: `URL escaping OK`. The command prints no credentials.

- [ ] **Step 8: Commit helpers and configuration**

Run:

```bash
git add charts/open-ai-canvas/templates/_helpers.tpl \
  charts/open-ai-canvas/templates/validate.yaml \
  charts/open-ai-canvas/templates/configmap.yaml \
  charts/open-ai-canvas/templates/secret.yaml
git commit -m "feat(open-ai-canvas): add configuration and validation"
```

---

### Task 3: ServiceAccount and backend PVC

**Files:**
- Create: `charts/open-ai-canvas/templates/serviceaccount.yaml`
- Create: `charts/open-ai-canvas/templates/pvc.yaml`

- [ ] **Step 1: Write the ServiceAccount template**

Create `charts/open-ai-canvas/templates/serviceaccount.yaml` with:

```gotemplate
{{- if .Values.serviceAccount.create }}
apiVersion: v1
kind: ServiceAccount
metadata:
  name: {{ include "oac.serviceAccountName" . }}
  labels:
    {{- include "oac.labels" . | nindent 4 }}
  {{- with .Values.serviceAccount.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
automountServiceAccountToken: false
{{- end }}
```

- [ ] **Step 2: Write the PVC template**

Create `charts/open-ai-canvas/templates/pvc.yaml` with:

```gotemplate
{{- if and .Values.persistence.data.enabled (not .Values.persistence.data.existingClaim) }}
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: {{ include "oac.dataClaimName" . }}
  labels:
    {{- include "oac.labels" . | nindent 4 }}
spec:
  accessModes:
    - {{ .Values.persistence.data.accessMode | quote }}
  {{- with .Values.persistence.data.storageClass }}
  storageClassName: {{ . | quote }}
  {{- end }}
  resources:
    requests:
      storage: {{ .Values.persistence.data.size | quote }}
{{- end }}
```

- [ ] **Step 3: Render all three persistence variants**

Run:

```bash
set -e
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --show-only templates/serviceaccount.yaml \
  --show-only templates/pvc.yaml >oac-pvc-default.yaml
grep -q 'kind: PersistentVolumeClaim' oac-pvc-default.yaml
grep -q 'storage: "10Gi"' oac-pvc-default.yaml
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --set persistence.data.enabled=false \
  --show-only templates/pvc.yaml >oac-pvc-empty.yaml
test ! -s oac-pvc-empty.yaml
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --set persistence.data.existingClaim=existing-data \
  --show-only templates/pvc.yaml >oac-pvc-existing.yaml
test ! -s oac-pvc-existing.yaml
rm -f oac-pvc-default.yaml oac-pvc-empty.yaml oac-pvc-existing.yaml
```

Expected: all commands succeed and no PVC is rendered for ephemeral or existing-claim modes.

- [ ] **Step 4: Commit storage and identity resources**

Run:

```bash
git add charts/open-ai-canvas/templates/serviceaccount.yaml charts/open-ai-canvas/templates/pvc.yaml
git commit -m "feat(open-ai-canvas): add service account and data PVC"
```

---

### Task 4: Web Deployment and Service

**Files:**
- Create: `charts/open-ai-canvas/templates/web-deployment.yaml`
- Create: `charts/open-ai-canvas/templates/web-service.yaml`

- [ ] **Step 1: Write the web Deployment**

Create `charts/open-ai-canvas/templates/web-deployment.yaml` with:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ include "oac.fullname" . }}-web
  labels:
    {{- include "oac.labels" . | nindent 4 }}
    app.kubernetes.io/component: web
spec:
  replicas: {{ .Values.web.replicaCount }}
  selector:
    matchLabels:
      {{- include "oac.selectorLabels" . | nindent 6 }}
      app.kubernetes.io/component: web
  template:
    metadata:
      labels:
        {{- include "oac.selectorLabels" . | nindent 8 }}
        app.kubernetes.io/component: web
    spec:
      serviceAccountName: {{ include "oac.serviceAccountName" . }}
      {{- include "oac.imagePullSecrets" . | nindent 6 }}
      {{- include "oac.scheduling" . | nindent 6 }}
      containers:
        - name: web
          image: {{ include "oac.image" (dict "root" . "component" "web") | quote }}
          imagePullPolicy: {{ .Values.images.pullPolicy }}
          command:
            - /bin/sh
            - -ec
          args:
            - |
              html_dir="${CANVAS_WEB_HTML_DIR:-/usr/share/nginx/html}"
              # Every web Pod has a private filesystem and no shared web volume.
              # The lock directory is empty; rmdir never recursively deletes data.
              rmdir "$html_dir/.canvas-publish-lock" 2>/dev/null || true
              sed -i 's#http://backend:8080#http://{{ include "oac.fullname" . }}-backend:8080#g' /etc/nginx/conf.d/default.conf
              exec /usr/local/bin/canvas-web-entrypoint
          ports:
            - name: http
              containerPort: 3000
              protocol: TCP
          {{- with .Values.web.extraEnv }}
          env:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          startupProbe:
            httpGet:
              path: /
              port: http
            periodSeconds: 5
            failureThreshold: 30
          readinessProbe:
            httpGet:
              path: /
              port: http
            periodSeconds: 10
            failureThreshold: 3
          livenessProbe:
            httpGet:
              path: /
              port: http
            periodSeconds: 10
            failureThreshold: 3
          resources:
            {{- toYaml .Values.web.resources | nindent 12 }}
```

- [ ] **Step 2: Write the web Service**

Create `charts/open-ai-canvas/templates/web-service.yaml` with:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: {{ include "oac.fullname" . }}-web
  labels:
    {{- include "oac.labels" . | nindent 4 }}
    app.kubernetes.io/component: web
  {{- with .Values.web.service.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  type: {{ .Values.web.service.type }}
  selector:
    {{- include "oac.selectorLabels" . | nindent 4 }}
    app.kubernetes.io/component: web
  ports:
    - name: http
      port: 3000
      targetPort: http
      protocol: TCP
      {{- if and (eq .Values.web.service.type "NodePort") .Values.web.service.nodePort }}
      nodePort: {{ .Values.web.service.nodePort }}
      {{- end }}
```

- [ ] **Step 3: Render web in ClusterIP and NodePort modes**

Run:

```bash
set -e
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --show-only templates/web-deployment.yaml \
  --show-only templates/web-service.yaml >oac-web.yaml
grep -q 'http://oac-test-open-ai-canvas-backend:8080' oac-web.yaml
grep -q 'rmdir "$html_dir/.canvas-publish-lock"' oac-web.yaml
grep -q 'nodePort: 30080' oac-web.yaml
grep -q 'containerPort: 3000' oac-web.yaml
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --set web.service.type=ClusterIP \
  --show-only templates/web-service.yaml >oac-web-clusterip.yaml
! grep -q 'nodePort:' oac-web-clusterip.yaml
rm -f oac-web.yaml oac-web-clusterip.yaml
```

Expected: all assertions pass. The fullname in the rendered sed command is `oac-test-open-ai-canvas` unless Helm truncates it; this release name is short enough.

- [ ] **Step 4: Commit web resources**

Run:

```bash
git add charts/open-ai-canvas/templates/web-deployment.yaml charts/open-ai-canvas/templates/web-service.yaml
git commit -m "feat(open-ai-canvas): add web deployment and service"
```

---

### Task 5: Backend Deployment and internal Service

**Files:**
- Create: `charts/open-ai-canvas/templates/backend-deployment.yaml`
- Create: `charts/open-ai-canvas/templates/backend-service.yaml`

- [ ] **Step 1: Write the backend Deployment**

Create `charts/open-ai-canvas/templates/backend-deployment.yaml` with:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ include "oac.fullname" . }}-backend
  labels:
    {{- include "oac.labels" . | nindent 4 }}
    app.kubernetes.io/component: backend
spec:
  replicas: {{ .Values.backend.replicaCount }}
  strategy:
    type: Recreate
  selector:
    matchLabels:
      {{- include "oac.selectorLabels" . | nindent 6 }}
      app.kubernetes.io/component: backend
  template:
    metadata:
      labels:
        {{- include "oac.selectorLabels" . | nindent 8 }}
        app.kubernetes.io/component: backend
      annotations:
        checksum/config: {{ include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
        checksum/secret: {{ include (print $.Template.BasePath "/secret.yaml") . | sha256sum }}
    spec:
      serviceAccountName: {{ include "oac.serviceAccountName" . }}
      automountServiceAccountToken: false
      terminationGracePeriodSeconds: {{ .Values.backend.terminationGracePeriodSeconds }}
      {{- include "oac.imagePullSecrets" . | nindent 6 }}
      {{- include "oac.scheduling" . | nindent 6 }}
      securityContext:
        {{- include "oac.podSecurityContext" . | nindent 8 }}
      initContainers:
        - name: publish-web-assets
          image: {{ include "oac.image" (dict "root" . "component" "web") | quote }}
          imagePullPolicy: {{ .Values.images.pullPolicy }}
          command:
            - /bin/sh
            - -ec
          args:
            - cp -R /opt/canvas-release/. /srv/web/
          securityContext:
            {{- include "oac.containerSecurityContext" . | nindent 12 }}
          volumeMounts:
            - name: web-assets
              mountPath: /srv/web
        - name: wait-for-migration
          image: {{ include "oac.image" (dict "root" . "component" "backend") | quote }}
          imagePullPolicy: {{ .Values.images.pullPolicy }}
          command:
            - /bin/sh
            - -ec
          args:
            - |
              until migrate-schema verify; do
                echo "schema is not current or PostgreSQL is unavailable; retrying in 5s"
                sleep 5
              done
          securityContext:
            {{- include "oac.containerSecurityContext" . | nindent 12 }}
          env:
            - name: CANVAS_DATABASE_DRIVER
              value: postgres
            {{- include "oac.databaseEnv" . | nindent 12 }}
      containers:
        - name: backend
          image: {{ include "oac.image" (dict "root" . "component" "backend") | quote }}
          imagePullPolicy: {{ .Values.images.pullPolicy }}
          envFrom:
            - configMapRef:
                name: {{ include "oac.fullname" . }}-config
            {{- with .Values.backend.extraEnvFrom }}
            {{- toYaml . | nindent 12 }}
            {{- end }}
          env:
            - name: CANVAS_DATABASE_DRIVER
              value: postgres
            - name: CANVAS_AUTO_MIGRATE
              value: "false"
            - name: CANVAS_BACKEND_DATA_DIR
              value: /data
            - name: CANVAS_BACKEND_ADDR
              value: ":8080"
            - name: CANVAS_WEB_INDEX_PATH
              value: /srv/web/index.html
            - name: GIN_MODE
              value: release
            - name: POD_IP
              valueFrom:
                fieldRef:
                  fieldPath: status.podIP
            {{- include "oac.databaseEnv" . | nindent 12 }}
            {{- include "oac.redisEnv" . | nindent 12 }}
            {{- if include "oac.agentConfigured" . }}
            - name: YINGCE_AGENT_URL
              value: {{ include "oac.agentUrl" . | quote }}
            - name: YINGCE_AGENT_BRIDGE_HOST
              value: {{ .Values.agent.bridgeHost | default "$(POD_IP)" | quote }}
            {{- include "oac.agentTokenEnv" . | nindent 12 }}
            {{- end }}
            {{- with .Values.backend.extraEnv }}
            {{- toYaml . | nindent 12 }}
            {{- end }}
          ports:
            - name: http
              containerPort: 8080
              protocol: TCP
          startupProbe:
            httpGet:
              path: /api/health/startup
              port: http
            periodSeconds: 5
            failureThreshold: 60
          readinessProbe:
            httpGet:
              path: /api/health/ready
              port: http
            periodSeconds: 10
            failureThreshold: 3
          livenessProbe:
            httpGet:
              path: /api/health/live
              port: http
            periodSeconds: 10
            failureThreshold: 3
          resources:
            {{- toYaml .Values.backend.resources | nindent 12 }}
          securityContext:
            {{- include "oac.containerSecurityContext" . | nindent 12 }}
          volumeMounts:
            - name: data
              mountPath: /data
            - name: web-assets
              mountPath: /srv/web
              readOnly: true
      volumes:
        - name: web-assets
          emptyDir: {}
        - name: data
          {{- if .Values.persistence.data.enabled }}
          persistentVolumeClaim:
            claimName: {{ include "oac.dataClaimName" . }}
          {{- else }}
          emptyDir: {}
          {{- end }}
```

The `envFrom` list always contains the ConfigMap entry, so the conditional `extraEnvFrom` block may be empty without producing a null required field.

- [ ] **Step 2: Write the backend Service**

Create `charts/open-ai-canvas/templates/backend-service.yaml` with:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: {{ include "oac.fullname" . }}-backend
  labels:
    {{- include "oac.labels" . | nindent 4 }}
    app.kubernetes.io/component: backend
spec:
  type: ClusterIP
  selector:
    {{- include "oac.selectorLabels" . | nindent 4 }}
    app.kubernetes.io/component: backend
  ports:
    - name: http
      port: 8080
      targetPort: http
      protocol: TCP
```

- [ ] **Step 3: Render and inspect backend wiring**

Run:

```bash
set -e
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --show-only templates/backend-deployment.yaml \
  --show-only templates/backend-service.yaml >oac-backend.yaml
grep -q 'strategy:' oac-backend.yaml
grep -q 'type: Recreate' oac-backend.yaml
grep -q 'CANVAS_AUTO_MIGRATE' oac-backend.yaml
grep -q 'value: "false"' oac-backend.yaml
grep -q 'migrate-schema verify' oac-backend.yaml
grep -q 'cp -R /opt/canvas-release/. /srv/web/' oac-backend.yaml
grep -q 'mountPath: /srv/web' oac-backend.yaml
grep -q 'YINGCE_AGENT_BRIDGE_HOST' oac-backend.yaml
grep -q 'value: "$(POD_IP)"' oac-backend.yaml
grep -q 'claimName: oac-test-open-ai-canvas-data' oac-backend.yaml
grep -q 'path: /api/health/ready' oac-backend.yaml
grep -q 'port: 8080' oac-backend.yaml
rm -f oac-backend.yaml
```

Expected: all assertions pass.

- [ ] **Step 4: Verify ephemeral data and extra environment rendering**

Run:

```bash
set -e
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --set persistence.data.enabled=false \
  --set backend.extraEnv[0].name=CANVAS_OIDC_ISSUER \
  --set backend.extraEnv[0].value=https://oidc.example.com \
  --show-only templates/backend-deployment.yaml >oac-backend-extra.yaml
grep -q 'emptyDir: {}' oac-backend-extra.yaml
grep -q 'CANVAS_OIDC_ISSUER' oac-backend-extra.yaml
grep -q 'https://oidc.example.com' oac-backend-extra.yaml
rm -f oac-backend-extra.yaml
```

Expected: backend renders with an ephemeral data volume and the advanced environment entry.

- [ ] **Step 5: Commit backend resources**

Run:

```bash
git add charts/open-ai-canvas/templates/backend-deployment.yaml charts/open-ai-canvas/templates/backend-service.yaml
git commit -m "feat(open-ai-canvas): add backend deployment and service"
```

---

### Task 6: Schema migration Job

**Files:**
- Create: `charts/open-ai-canvas/templates/migrate-job.yaml`

> **Review amendment (2026-12-17):** The initial revision-based name and single-container snippet below are retained as implementation history. The reviewed implementation instead uses `oac.migrationJobName` in `_helpers.tpl`, producing `<fullname>-migrate-<10 lowercase hex>` from the documented deterministic SHA-256 seed, and places a `wait-for-database` init container before `migrate-schema up`. It also validates `migrate` types and numeric bounds and guards rendering when `migrate` is null. See design §4.7 and validation rule 16 for current expectations.

- [ ] **Step 1: Write the per-revision Job**

Create `charts/open-ai-canvas/templates/migrate-job.yaml` with:

```yaml
apiVersion: batch/v1
kind: Job
metadata:
  name: {{ include "oac.fullname" . }}-migrate-{{ .Release.Revision }}
  labels:
    {{- include "oac.labels" . | nindent 4 }}
    app.kubernetes.io/component: migration
spec:
  backoffLimit: {{ .Values.migrate.backoffLimit }}
  activeDeadlineSeconds: {{ .Values.migrate.activeDeadlineSeconds }}
  {{- if not (kindIs "invalid" .Values.migrate.ttlSecondsAfterFinished) }}
  ttlSecondsAfterFinished: {{ .Values.migrate.ttlSecondsAfterFinished }}
  {{- end }}
  template:
    metadata:
      labels:
        {{- include "oac.selectorLabels" . | nindent 8 }}
        app.kubernetes.io/component: migration
    spec:
      restartPolicy: Never
      serviceAccountName: {{ include "oac.serviceAccountName" . }}
      automountServiceAccountToken: false
      {{- include "oac.imagePullSecrets" . | nindent 6 }}
      {{- include "oac.scheduling" . | nindent 6 }}
      securityContext:
        {{- include "oac.podSecurityContext" . | nindent 8 }}
      containers:
        - name: migrate
          image: {{ include "oac.image" (dict "root" . "component" "backend") | quote }}
          imagePullPolicy: {{ .Values.images.pullPolicy }}
          command:
            - migrate-schema
          args:
            - up
          env:
            - name: CANVAS_DATABASE_DRIVER
              value: postgres
            {{- include "oac.databaseEnv" . | nindent 12 }}
          resources:
            {{- toYaml .Values.migrate.resources | nindent 12 }}
          securityContext:
            {{- include "oac.containerSecurityContext" . | nindent 12 }}
```

- [ ] **Step 2: Render the default and TTL variants**

Run:

```bash
set -e
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --show-only templates/migrate-job.yaml >oac-migrate.yaml
grep -q 'name: oac-test-open-ai-canvas-migrate-1' oac-migrate.yaml
grep -q 'command:' oac-migrate.yaml
grep -q 'migrate-schema' oac-migrate.yaml
grep -q 'args:' oac-migrate.yaml
grep -q -- '- up' oac-migrate.yaml
! grep -q 'ttlSecondsAfterFinished' oac-migrate.yaml
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --set migrate.ttlSecondsAfterFinished=86400 \
  --show-only templates/migrate-job.yaml >oac-migrate-ttl.yaml
grep -q 'ttlSecondsAfterFinished: 86400' oac-migrate-ttl.yaml
rm -f oac-migrate.yaml oac-migrate-ttl.yaml
```

Expected: the default retains the Job, while the explicit TTL renders.

- [ ] **Step 3: Commit migration resources**

Run:

```bash
git add charts/open-ai-canvas/templates/migrate-job.yaml
git commit -m "feat(open-ai-canvas): add schema migration job"
```

---

### Task 7: Agent Deployment and Service

**Files:**
- Create: `charts/open-ai-canvas/templates/agent-deployment.yaml`
- Create: `charts/open-ai-canvas/templates/agent-service.yaml`

- [ ] **Step 1: Write the agent Deployment**

Create `charts/open-ai-canvas/templates/agent-deployment.yaml` with:

```gotemplate
{{- if and (kindIs "map" .Values.agent) .Values.agent.enabled }}
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ include "oac.fullname" . }}-agent
  labels:
    {{- include "oac.labels" . | nindent 4 }}
    app.kubernetes.io/component: agent
spec:
  replicas: {{ .Values.agent.replicaCount }}
  strategy:
    type: Recreate
  selector:
    matchLabels:
      {{- include "oac.selectorLabels" . | nindent 6 }}
      app.kubernetes.io/component: agent
  template:
    metadata:
      labels:
        {{- include "oac.selectorLabels" . | nindent 8 }}
        app.kubernetes.io/component: agent
      annotations:
        checksum/secret: {{ include (print $.Template.BasePath "/secret.yaml") . | sha256sum }}
    spec:
      serviceAccountName: {{ include "oac.serviceAccountName" . }}
      automountServiceAccountToken: false
      # Cover the upstream 60s maximum kill grace plus cleanup.
      terminationGracePeriodSeconds: 90
      {{- include "oac.imagePullSecrets" . | nindent 6 }}
      {{- include "oac.scheduling" . | nindent 6 }}
      securityContext:
        {{- include "oac.podSecurityContext" . | nindent 8 }}
      containers:
        - name: agent
          image: {{ include "oac.image" (dict "root" . "component" "agent") | quote }}
          imagePullPolicy: {{ .Values.images.pullPolicy }}
          env:
            {{- include "oac.agentTokenEnv" . | nindent 12 }}
            - name: MAX_CONCURRENT_SESSIONS
              value: {{ .Values.agent.maxSessions | quote }}
            - name: YINGCE_AGENT_SESSION_CAP
              value: {{ .Values.agent.sessionCap | quote }}
            - name: NODE_MAX_OLD_SPACE_SIZE
              value: {{ .Values.agent.nodeMemoryMB | quote }}
            - name: YINGCE_AGENT_MAX_QUEUE
              value: {{ .Values.agent.maxQueue | quote }}
            - name: YINGCE_AGENT_QUEUE_TIMEOUT_SECONDS
              value: {{ .Values.agent.queueTimeoutSeconds | quote }}
            - name: YINGCE_AGENT_BODY_TIMEOUT_SECONDS
              value: {{ .Values.agent.bodyTimeoutSeconds | quote }}
            - name: YINGCE_AGENT_KILL_GRACE_SECONDS
              value: {{ .Values.agent.killGraceSeconds | quote }}
            - name: YINGCE_AGENT_ORPHAN_TTL_SECONDS
              value: {{ .Values.agent.orphanTTLSeconds | quote }}
            {{- with .Values.agent.extraEnv }}
            {{- toYaml . | nindent 12 }}
            {{- end }}
          ports:
            - name: http
              containerPort: 8081
              protocol: TCP
          startupProbe:
            httpGet:
              path: /healthz
              port: http
            periodSeconds: 5
            failureThreshold: 30
          readinessProbe:
            httpGet:
              path: /healthz
              port: http
            periodSeconds: 10
            failureThreshold: 3
          livenessProbe:
            httpGet:
              path: /healthz
              port: http
            periodSeconds: 10
            failureThreshold: 3
          resources:
            {{- toYaml .Values.agent.resources | nindent 12 }}
          securityContext:
            {{- include "oac.containerSecurityContext" . | nindent 12 }}
            readOnlyRootFilesystem: true
          volumeMounts:
            - name: tmp
              mountPath: /tmp
      volumes:
        - name: tmp
          emptyDir:
            medium: Memory
            sizeLimit: {{ dig "tmpfs" "sizeLimit" "" .Values.agent | toString | quote }}
{{- end }}
```

- [ ] **Step 2: Write the agent Service**

Create `charts/open-ai-canvas/templates/agent-service.yaml` with:

```gotemplate
{{- if and (kindIs "map" .Values.agent) .Values.agent.enabled }}
apiVersion: v1
kind: Service
metadata:
  name: {{ include "oac.fullname" . }}-agent
  labels:
    {{- include "oac.labels" . | nindent 4 }}
    app.kubernetes.io/component: agent
spec:
  type: ClusterIP
  selector:
    {{- include "oac.selectorLabels" . | nindent 4 }}
    app.kubernetes.io/component: agent
  ports:
    - name: http
      port: 8081
      targetPort: http
      protocol: TCP
{{- end }}
```

- [ ] **Step 3: Render in-cluster and external-agent modes**

Run:

```bash
set -e
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --show-only templates/agent-deployment.yaml \
  --show-only templates/agent-service.yaml >oac-agent.yaml
grep -q 'name: oac-test-open-ai-canvas-agent' oac-agent.yaml
grep -q 'MAX_CONCURRENT_SESSIONS' oac-agent.yaml
grep -q 'readOnlyRootFilesystem: true' oac-agent.yaml
grep -q 'medium: Memory' oac-agent.yaml
grep -q 'sizeLimit: "512Mi"' oac-agent.yaml
grep -q 'terminationGracePeriodSeconds: 90' oac-agent.yaml
grep -q 'path: /healthz' oac-agent.yaml
grep -q 'port: 8081' oac-agent.yaml
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --set agent.enabled=false \
  --set agent.externalURL=http://external-agent.example.com:8081 \
  --show-only templates/backend-deployment.yaml >oac-agent-external.yaml
grep -q 'value: "http://external-agent.example.com:8081"' oac-agent-external.yaml
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --set agent.enabled=false >oac-agent-disabled.yaml
python - <<'PY'
import yaml

with open("oac-agent-disabled.yaml", encoding="utf-8") as stream:
    docs = [doc for doc in yaml.safe_load_all(stream) if doc]

assert not [
    doc for doc in docs
    if doc.get("kind") in {"Deployment", "Service"}
    and doc.get("metadata", {}).get("name", "").endswith("-agent")
]
workload_kinds = {"Deployment", "StatefulSet", "DaemonSet", "Pod", "Job", "CronJob"}
assert not [
    doc for doc in docs
    if doc.get("kind") in workload_kinds
    and doc.get("metadata", {}).get("labels", {}).get("app.kubernetes.io/component") == "agent"
]
backend = next(
    doc for doc in docs
    if doc.get("kind") == "Deployment"
    and doc.get("metadata", {}).get("name", "").endswith("-backend")
)
env = {
    entry["name"]
    for entry in backend["spec"]["template"]["spec"]["containers"][0].get("env", [])
}
assert not {"YINGCE_AGENT_URL", "YINGCE_AGENT_BRIDGE_HOST", "YINGCE_AGENT_TOKEN"} & env
PY
rm -f oac-agent.yaml oac-agent-external.yaml oac-agent-disabled.yaml
```

Do not use `--show-only templates/agent-deployment.yaml` for the disabled assertion: with Helm 3.22.1, a wholly empty guarded template can exit with `could not find template`. The full-render parse above verifies the absence of Agent Deployments, Services, and `component=agent` workloads, and also checks embedded-mode backend environment omission.

Expected: the in-cluster Agent renders with hardening, a 90-second Pod grace period, and a quoted memory-backed tmpfs; disabled mode renders no Agent resources, the backend uses the external URL when supplied, and embedded mode omits all three Agent environment variables.

Also render every runtime field at its minimum and maximum. For each of the eight fields, verify that below-minimum, above-maximum, and fractional values fail with a message naming that field. Verify `agent.enabled=notbool`, `--set-string agent.enabled=false`, `agent=null`, `agent.tmpfs=null`, `agent.tmpfs.sizeLimit=not-a-quantity`, and `agent.extraEnv={}` fail cleanly; verify valid integer/decimal/string quantities and `agent.extraEnv` append behavior. When `agent.enabled=false`, unused invalid runtime ranges and tmpfs/extraEnv settings must not be validated. Verify direct tokens shorter than 32 characters, CJK text, and leading/trailing/internal whitespace fail, while a 64-hex-character token and `existingSecret` mode render. The external Secret is not inspected; its exact-token and rotation requirements are documented in values and the README plan.

- [ ] **Step 4: Commit agent resources**

Run:

```bash
git add charts/open-ai-canvas/templates/agent-deployment.yaml charts/open-ai-canvas/templates/agent-service.yaml
git commit -m "feat(open-ai-canvas): add agent runtime"
```

- [ ] **Step 5: Apply runtime-validation review fixes**

Add the field-specific Agent range/type checks and direct-token ASCII check to `oac.validateValues`, keep disabled-mode checks limited to the boolean and external URL, and use map-safe Agent access in the templates and helpers. Keep the literal 90-second Agent termination grace and quoted tmpfs quantity shown above. Document the ranges and token semantics in the design and values comments, and update the Task 9 README plan with external-Secret exact-token and restart requirements. Commit these follow-up changes together:

```bash
git add charts/open-ai-canvas/templates/_helpers.tpl \
  charts/open-ai-canvas/templates/agent-deployment.yaml \
  charts/open-ai-canvas/templates/agent-service.yaml \
  charts/open-ai-canvas/values.yaml \
  docs/superpowers/specs/2026-12-17-open-ai-canvas-helm-chart-design.md \
  docs/superpowers/plans/2026-12-17-open-ai-canvas-helm-chart.md
git commit -m "fix(open-ai-canvas): validate agent runtime settings"
```

---

### Task 8: Ingress and NOTES.txt

**Files:**
- Create: `charts/open-ai-canvas/templates/ingress.yaml`
- Create: `charts/open-ai-canvas/templates/NOTES.txt`

- [ ] **Step 1: Write the Ingress template**

Create `charts/open-ai-canvas/templates/ingress.yaml` with:

```gotemplate
{{- if .Values.ingress.enabled }}
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: {{ include "oac.fullname" . }}
  labels:
    {{- include "oac.labels" . | nindent 4 }}
  {{- with .Values.ingress.annotations }}
  annotations:
    {{- toYaml . | nindent 4 }}
  {{- end }}
spec:
  {{- with .Values.ingress.className }}
  ingressClassName: {{ . | quote }}
  {{- end }}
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
                name: {{ include "oac.fullname" $ }}-web
                port:
                  number: 3000
    {{- end }}
{{- end }}
```

- [ ] **Step 2: Write NOTES.txt**

Create `charts/open-ai-canvas/templates/NOTES.txt` with:

```gotemplate
{{- $publicBaseURL := "" -}}
{{- if kindIs "map" .Values.config -}}
{{- $publicBaseURL = get .Values.config "publicBaseURL" | default "" -}}
{{- end -}}
Open AI Canvas has been installed as release {{ .Release.Name }} in namespace {{ .Release.Namespace }}.

{{ if and (kindIs "map" .Values.ingress) .Values.ingress.enabled -}}
{{- if $publicBaseURL -}}
Access the application at:
  {{ $publicBaseURL }}
{{ else -}}
Ingress is configured for these host(s):
{{ range .Values.ingress.hosts }}  {{ . }}
{{ end -}}
Use the public scheme configured on your Ingress controller or external load balancer.
{{- end }}
{{ else if eq .Values.web.service.type "NodePort" -}}
The web Service is NodePort. Discover its allocated port with:
  kubectl get svc {{ include "oac.fullname" . }}-web -n {{ .Release.Namespace }}
{{ else if eq .Values.web.service.type "LoadBalancer" -}}
The web Service is LoadBalancer. Discover its address with:
  kubectl get svc {{ include "oac.fullname" . }}-web -n {{ .Release.Namespace }}
{{ else -}}
Forward the web port to your workstation:
  kubectl port-forward svc/{{ include "oac.fullname" . }}-web 3000:3000 -n {{ .Release.Namespace }}
Then open http://127.0.0.1:3000
{{- end }}

Before exposing the instance publicly:
  1. Set config.publicBaseURL and config.corsOrigins to the exact HTTPS origin.
  2. Keep public registration disabled unless you intentionally enable it.
  3. Back up the backend /data volume; it contains media, backups and the settings key.
  4. Review private-upstream and MCP host allowlists for your network.

Schema migrations run in Job {{ include "oac.migrationJobName" . }}.
Check it with:
  kubectl get job {{ include "oac.migrationJobName" . }} -n {{ .Release.Namespace }}
If migrate.ttlSecondsAfterFinished is set, Kubernetes may delete the Job after completion; export its logs and status promptly.

These install notes do not include configured credentials.
```

When `config.publicBaseURL` is non-empty, NOTES prints that exact public origin once. Otherwise it prints bare Ingress hosts and scheme-neutral guidance. It never infers HTTP/HTTPS from TLS or constructs a URL from a wildcard host. NodePort, LoadBalancer, and ClusterIP instructions remain unchanged.

- [ ] **Step 3: Render Ingress and install notes**

Run:

```bash
set -e
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --show-only templates/ingress.yaml >oac-ingress.yaml
grep -q 'kind: Ingress' oac-ingress.yaml
grep -q 'host: "canvas.ci.example.com"' oac-ingress.yaml
grep -q 'name: oac-test-open-ai-canvas-web' oac-ingress.yaml
grep -q 'number: 3000' oac-ingress.yaml
grep -q 'secretName: canvas-ci-tls' oac-ingress.yaml
helm install oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --dry-run=client --disable-openapi-validation --output json >oac-install.json
python -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8"))["info"]["notes"], end="")' \
  oac-install.json >oac-notes.txt
grep -q 'Schema migrations run in Job' oac-notes.txt
grep -Fq 'https://canvas.ci.example.com' oac-notes.txt
test "$(grep -Fc 'https://canvas.ci.example.com' oac-notes.txt)" -eq 1
! grep -Fq 'http://canvas.ci.example.com' oac-notes.txt
grep -Fq 'If migrate.ttlSecondsAfterFinished is set, Kubernetes may delete the Job after completion; export its logs and status promptly.' oac-notes.txt
! grep -q 'ci-postgres-password' oac-notes.txt
! grep -q '0123456789abcdef0123456789abcdef' oac-notes.txt
rm -f oac-ingress.yaml oac-install.json oac-notes.txt
```

Expected: Ingress and notes render, the CI public URL appears once without a duplicate or scheme-guessed URL, and only the extracted install notes contain no CI credential values. Repeat NOTES with `config.publicBaseURL=""` and a wildcard Ingress host: expect the bare host, scheme-neutral guidance, and no constructed HTTP/HTTPS URL. NodePort, LoadBalancer, and ClusterIP branches must retain their existing instructions, and every branch must name the exact migration Job and include the TTL warning. Never grep `oac-install.json` or the full dry-run manifest for the credential-absence assertion: full dry-run output intentionally contains all manifests, including chart-managed Secret `stringData`. Secret placement checks remain in Task 9. On a machine without a cluster, the client dry-run may use only a temporary loopback fake discovery API, cleaned up afterward.

- [ ] **Step 4: Commit exposure and notes**

**Task 8 validation amendment:** Require `ingress` to be a map and `ingress.enabled` to be a boolean. Only when enabled, require a non-null `className` to be a string; null/omitted className, annotations, and TLS mean omission. A non-null annotations map must have only string keys and values, rejecting null/numeric/boolean values. A non-null TLS value must be a list whose entries are maps; each present `secretName` must be a string and each present `hosts` must be a list, with explicit null/wrong types rejected inside TLS entries, while empty TLS lists and empty optional secretName/hosts are allowed. The Ingress `hosts` list remains non-empty, and both Ingress and TLS hosts must satisfy `^(\*\.)?[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?(\.[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?)*$` with total length at most 253. This permits one ordinary DNS label or at most one leading `*.` label, and rejects schemes, ports, paths, whitespace, uppercase, underscores, bare `*`, and extra wildcards. Skip unused nested settings when disabled and use the map-safe ingress/NOTES guard so null ingress fails cleanly instead of causing a nil-pointer error. Document these rules in design §5.

Run:

```bash
git add charts/open-ai-canvas/templates/ingress.yaml \
  charts/open-ai-canvas/templates/NOTES.txt \
  charts/open-ai-canvas/templates/_helpers.tpl \
  charts/open-ai-canvas/values.yaml \
  docs/superpowers/specs/2026-12-17-open-ai-canvas-helm-chart-design.md \
  docs/superpowers/plans/2026-12-17-open-ai-canvas-helm-chart.md
git commit -m "feat(open-ai-canvas): add ingress and install notes"
```

**Task 8 review follow-up:** Keep the credential-scope correction, public-origin/scheme-neutral NOTES behavior, migration TTL warning, and nested Ingress validation as a separate follow-up commit; do not amend the completed Task 8 feature commit. Update the design/plan and values comments together, then commit:

```bash
git add charts/open-ai-canvas/templates/NOTES.txt \
  charts/open-ai-canvas/templates/_helpers.tpl \
  charts/open-ai-canvas/values.yaml \
  docs/superpowers/specs/2026-12-17-open-ai-canvas-helm-chart-design.md \
  docs/superpowers/plans/2026-12-17-open-ai-canvas-helm-chart.md
git commit -m "fix(open-ai-canvas): clarify install notes and ingress validation"
```

---

### Task 9: README, full verification, landing page, and final commit

**Files:**
- Create: `charts/open-ai-canvas/README.md`
- Possibly modify: `index.html`

- [ ] **Step 1: Write the operations README**

Create `charts/open-ai-canvas/README.md` with:

```markdown
# Open AI Canvas Helm Chart

Deploys [Open AI Canvas / 影策](https://github.com/ddcat-ai/open-ai-canvas) on Kubernetes. The chart pins upstream release `1.9.2` and provides:

- Nginx web UI and reverse proxy on port 3000;
- Go backend on port 8080;
- optional `yingce-agent` runtime on port 8081;
- PostgreSQL schema migration Job and backend migration wait;
- persistent backend `/data`;
- optional Bitnami PostgreSQL and Redis subcharts;
- optional Ingress and explicit NodePort settings.

The backend and agent remain cluster-internal. Only the web Service is intended for public exposure.

## Prerequisites

- Kubernetes 1.27 or newer;
- Helm 3.12 or newer;
- a default StorageClass, or explicit `persistence.data.storageClass` and database persistence settings;
- sufficient resources for media processing and the Agent. The default limits are not a capacity recommendation for production.

## Quick start

Generate distinct secrets:

```bash
openssl rand -hex 24   # PostgreSQL password
openssl rand -hex 24   # Redis password
openssl rand -hex 32   # Agent token; upstream requires at least 32 characters
```

Create a values file containing:

```yaml
postgresql:
  auth:
    password: "<generated-postgresql-password>"

redis:
  auth:
    password: "<generated-redis-password>"

secrets:
  agentToken: "<generated-agent-token>"

config:
  publicBaseURL: "https://canvas.example.com"
  corsOrigins: "https://canvas.example.com"

ingress:
  enabled: true
  className: nginx
  hosts:
    - canvas.example.com
  tls:
    - hosts:
        - canvas.example.com
      secretName: canvas-tls
```

Install:

```bash
helm dependency update charts/open-ai-canvas
helm upgrade --install open-ai-canvas charts/open-ai-canvas \
  --namespace canvas --create-namespace \
  -f values-canvas.yaml
```

Do not commit a real values file containing credentials. Registration is disabled by default. Set `config.registrationEnabled=true` only if you intentionally allow public account creation.

## External PostgreSQL and Redis

Disable the bundled subcharts and provide connection URLs directly:

```yaml
postgresql:
  enabled: false
redis:
  enabled: false

secrets:
  databaseUrl: "postgresql://canvas:password@postgres.example.com:5432/open_ai_canvas?sslmode=require"
  redisUrl: "rediss://:password@redis.example.com:6380/0"
  agentToken: "<generated-agent-token>"
```

A direct `secrets.agentToken` must contain at least 32 printable, non-whitespace ASCII characters (`!` through `~`). Do not add spaces or a trailing newline. The backend trims the token before sending it, while the Node Agent compares the raw string and counts UTF-16 code units; the ASCII rule keeps byte and JavaScript lengths identical and prevents invisible mismatches. `openssl rand -hex 32` produces a valid 64-character token.

Prefer an externally managed Secret:

```yaml
postgresql:
  enabled: false
redis:
  enabled: false
secrets:
  existingSecret: canvas-runtime-secrets
```

That Secret must contain:

- `DATABASE_URL`;
- `REDIS_URL`;
- `YINGCE_AGENT_TOKEN` when the in-cluster or external Agent is enabled.

The parent chart performs no `lookup` of `secrets.existingSecret`, needs no permission from its own templates to read that Secret, and cannot inspect the external Agent token. Its `YINGCE_AGENT_TOKEN` value must be exactly the shared token, with no surrounding whitespace or trailing newline. If either bundled database subchart remains enabled, that subchart's own password-management lookup behavior may still occur and require Secret-read permission. When `existingSecret` is used with a bundled subchart, the externally supplied URL must match that subchart's Service and credentials; the parent chart does not derive or reconcile it.

Changing the token in an `existingSecret` does not automatically roll workloads that reference it. After rotating a token used by an Agent, restart BOTH the backend and the in-cluster Agent together (when present), and restart any externally hosted Agent as well. Running Pods continue using the old token until restarted. The chart's `checksum/secret` annotation hashes only the chart-managed Secret; it cannot detect changes to an external Secret. With direct `secrets.agentToken`, changing the chart value updates that checksum and rolls the backend whenever an in-cluster or external Agent is configured, and also rolls the in-cluster Agent when enabled. In embedded mode (`agent.enabled=false` and `agent.externalURL=""`), no token is rendered, so changing an unused direct token leaves the Secret checksum unchanged and does not roll workloads.

The bundled host helpers honor each subchart's `nameOverride` and `fullnameOverride`; usual defaults are `<release>-postgresql` and `<release>-redis-master`. Set `postgresql.host` or `redis.host` explicitly if the database is exposed through another Service.

## Agent modes

Default mode deploys the Agent and configures `YINGCE_AGENT_URL=http://<release>-open-ai-canvas-agent:8081`. The backend advertises its Pod IP for the Agent's temporary callback bridge. The Agent Pod has a fixed 90-second termination grace period, covering the upstream maximum 60-second kill grace plus cleanup even when `extraEnv` overrides the kill-grace setting.

To use an external Agent:

```yaml
agent:
  enabled: false
  externalURL: "http://agent.example.com:8081"
secrets:
  agentToken: "<shared-token>"
```

The external Agent must be able to reach backend Pod IPs and the ephemeral bridge port. Set `agent.bridgeHost` if the default Pod IP is not reachable from that Agent.

To disable the remote Agent and use the backend's embedded runtime:

```yaml
agent:
  enabled: false
  externalURL: ""
```

## Advanced configuration

`backend.extraEnv` and `backend.extraEnvFrom` cover OIDC, object storage, proxies, payment plugins, and other upstream variables without a dedicated values key for every setting. For example:

```yaml
backend:
  extraEnv:
    - name: CANVAS_OIDC_ISSUER
      value: "https://id.example.com"
    - name: CANVAS_OIDC_CLIENT_ID
      value: "canvas"
    - name: CANVAS_OIDC_REDIRECT_URL
      value: "https://canvas.example.com/api/auth/oidc/callback"
    - name: CANVAS_OIDC_CLIENT_SECRET
      valueFrom:
        secretKeyRef:
          name: canvas-oidc
          key: client-secret
```

Use `backend.extraEnvFrom` for a Secret containing several environment variables. Managed variables are rendered before `extraEnv`, so explicit entries can override them; changing an externally managed Secret does not automatically roll the Pod unless another rollout mechanism updates the Deployment.

Private model and MCP upstream access is denied by default. Use `config.allowedPrivateUpstreamHosts` and `config.mcpAllowedPrivateHosts` only for explicitly trusted exact hostnames. Do not add schemes, ports, or paths.

## Ingress, uploads, WebSockets, and SSE

The upstream Nginx configuration already contains dedicated proxy behavior for realtime WebSockets, task/event SSE streams, and large API uploads. Configure the ingress controller's limits and timeouts for your deployment. For ingress-nginx, useful starting annotations are:

```yaml
ingress:
  annotations:
    nginx.ingress.kubernetes.io/proxy-body-size: "1024m"
    nginx.ingress.kubernetes.io/proxy-read-timeout: "3600"
    nginx.ingress.kubernetes.io/proxy-send-timeout: "3600"
```

These are controller-specific settings, not universal Ingress semantics. TLS may be terminated by the ingress controller or an upstream load balancer. If TLS is terminated outside this Ingress, still set `config.publicBaseURL` and `config.corsOrigins` to the public HTTPS origin.

## Persistence and backup

The backend writes uploaded media, backups, and the settings key to `/data`. Back up this volume together with PostgreSQL. The settings key is required to decrypt protected configuration; losing it can make restored database secrets unreadable.

Defaults:

```yaml
persistence:
  data:
    enabled: true
    existingClaim: ""
    storageClass: ""
    accessMode: ReadWriteOnce
    size: 10Gi
```

An `existingClaim` skips PVC creation. `enabled=false` uses an ephemeral `emptyDir` and loses data when the Pod is replaced. The backend is intentionally limited to one replica and uses `Recreate`; horizontal scaling requires shared media storage and additional runtime/bridge design.

PostgreSQL and Redis persistence are controlled by `postgresql.primary.persistence` and `redis.master.persistence`. Redis uses AOF by default. Test database and `/data` restores before relying on backups.

## Migrations and upgrades

The backend starts with `CANVAS_AUTO_MIGRATE=false`. Job `<fullname>-migrate-<10 lowercase hex characters>` runs `migrate-schema up` after a `wait-for-database` init container runs `migrate-schema status` until PostgreSQL is reachable; the backend's `wait-for-migration` init container then runs `migrate-schema verify` until the schema is current.

With null TTL, the current Job remains inspectable after completion or failure unless deleted or TTL-cleaned. It is not guaranteed to remain across a later ordinary Helm upgrade, because Helm can delete the old hash-named Job absent from the new manifest; uninstall also deletes release resources. Export Job logs before a later upgrade if long-term retention is needed. Set:

```yaml
migrate:
  ttlSecondsAfterFinished: 86400
```

to enable Kubernetes TTL cleanup. Review upstream release notes and back up both PostgreSQL and `/data` before upgrading. Chart version `0.1.0` and app version `1.9.2` are independent: later chart changes do not necessarily change the application image.

## Image and registry mirrors

Each component has `images.<component>.repository` and optional `images.<component>.tag`; an empty tag uses `appVersion`. Pull secrets can be set with `imagePullSecrets`.

The pinned database subcharts are PostgreSQL `16.7.27` (application `17.6.0`) and Redis `20.13.4` (application `7.4.3`). Their `image.registry`, `image.repository`, and `image.tag` values can be overridden for a private registry or a digest/mirror tag. Database image availability was not verified from this chart's development environment.

## Values overview

| Key | Purpose |
| --- | --- |
| `config.*` | Registration, CORS, public URL, private-upstream policy, concurrency, shutdown, and logging |
| `secrets.*` | Direct URLs/token or one externally managed Secret |
| `postgresql.*` / `redis.*` | Bundled service, credentials, host override, and persistence |
| `persistence.data.*` | Backend media/settings claim |
| `migrate.*` | Job retries, deadline, TTL, and resources |
| `web.*` | Web replicas, Service type/nodePort/annotations, resources, and extra environment |
| `backend.*` | Singleton backend, grace period, resources, and advanced environment |
| `agent.*` | In-cluster/external mode, token settings, runtime limits, tmpfs, and resources |
| `nodeSelector`, `tolerations`, `affinity` | Global Pod scheduling |
| `ingress.*` | Class, annotations, hosts, and TLS |

See [`values.yaml`](values.yaml) for every default and detailed comments.

## Verification scope

The chart CI renders with Kubernetes `1.32.0` schemas and runs `helm lint`. Local verification for the initial chart also covers external Secret mode, external Agent mode, URL escaping, Ingress/NodePort rendering, and fail-fast validation. No live-cluster installation, database migration, image pull, or browser end-to-end test is implied by rendering alone.
```

- [ ] **Step 2: Run lint, rendering, and kubeconform**

Run:

```bash
set -euo pipefail
helm dependency update charts/open-ai-canvas
helm lint charts/open-ai-canvas
helm template --kube-version 1.32.0 open-ai-canvas-ci charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml >oac-full.yaml
kubeconform -kubernetes-version 1.32.0 -ignore-missing-schemas -summary oac-full.yaml
```

Expected: lint reports `0 chart(s) failed`; kubeconform reports `Invalid: 0` and no validation errors. If kubeconform reports a schema download error rather than `Invalid`, retry after network access is available and distinguish that infrastructure error from an invalid resource.

- [ ] **Step 3: Verify external Secret and external Agent rendering**

Run:

```bash
set -euo pipefail
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --set postgresql.enabled=false \
  --set redis.enabled=false \
  --set secrets.existingSecret=canvas-runtime-secrets \
  --set secrets.agentToken="" >oac-external.yaml
! grep -q '^kind: Secret$' oac-external.yaml
grep -q 'name: canvas-runtime-secrets' oac-external.yaml
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml \
  --set agent.enabled=false \
  --set agent.externalURL=http://external-agent:8081 >oac-external-agent.yaml
grep -q 'value: "http://external-agent:8081"' oac-external-agent.yaml
```

Expected: no chart-managed Secret in existing-Secret mode, and both external variants render.

- [ ] **Step 4: Run all negative validation probes**

Run:

```bash
set -euo pipefail
expect_failure() {
  expected="$1"
  shift
  if helm template oac-test charts/open-ai-canvas \
      -f charts/open-ai-canvas/ci/test-values.yaml "$@" >oac-negative.yaml 2>&1; then
    echo "expected failure for: $expected"
    return 1
  fi
  grep -q "$expected" oac-negative.yaml || {
    echo "missing expected error: $expected"
    cat oac-negative.yaml
    return 1
  }
}

expect_failure 'secrets.agentToken must contain at least 32 characters' \
  --set secrets.agentToken=short
expect_failure 'secrets.databaseUrl is required' \
  --set postgresql.enabled=false
expect_failure 'backend.replicaCount must be exactly 1' \
  --set backend.replicaCount=2
expect_failure 'web.service.nodePort must be between 30000 and 32767' \
  --set web.service.nodePort=80
expect_failure 'ingress.hosts must be a list' \
  --set ingress.hosts=null
expect_failure 'contains REPLACE_ME/CHANGE-ME' \
  --set secrets.agentToken=CHANGE-ME-0123456789abcdef0123456789
expect_failure 'must produce an RFC 1123 label' \
  --set fullnameOverride='Invalid_Name'
rm -f oac-negative.yaml
```

Expected: every probe fails with its intended validation message. If Helm rejects `--set ingress.hosts=null` before template rendering, place `ingress:\n  hosts: null` in a temporary values file and pass `-f` that file; the expected chart error is unchanged.

- [ ] **Step 5: Confirm secrets never enter the ConfigMap**

Run:

```bash
helm template oac-test charts/open-ai-canvas \
  -f charts/open-ai-canvas/ci/test-values.yaml >oac-full.yaml
python -I -c "import sys,yaml; docs=[d for d in yaml.safe_load_all(open(sys.argv[1],encoding='utf-8')) if isinstance(d,dict)]; cms=[d for d in docs if d.get('kind')=='ConfigMap' and d.get('metadata',{}).get('name','').endswith('-config')]; assert len(cms)==1; keys=set(cms[0].get('data',{})); assert not ({'DATABASE_URL','REDIS_URL','YINGCE_AGENT_TOKEN'} & keys); secrets=[d for d in docs if d.get('kind')=='Secret']; assert any(d.get('stringData',{}).get('DATABASE_URL') for d in secrets); assert any(d.get('stringData',{}).get('YINGCE_AGENT_TOKEN') for d in secrets); print('Secret placement OK:',len(docs),'resources')" "$(pwd -W)/oac-full.yaml"
rm -f oac-full.yaml oac-external.yaml oac-external-agent.yaml
```

Expected: `Secret placement OK: ... resources`; no credential value is printed.

- [ ] **Step 6: Check the landing page and repository hygiene**

Run:

```bash
python scripts/generate_index_html.py
python scripts/generate_index_html.py --check
git diff --check
git status --short
```

Expected: the generator check passes and `git diff --check` reports no whitespace errors. The new chart files and possibly `index.html` are listed; `.mirasim/` remains untouched and untracked. If `index.html` changed, inspect the diff and include it in the final commit.

- [ ] **Step 7: Commit documentation and any generated landing-page update**

Run:

```bash
git add charts/open-ai-canvas/README.md
if ! git diff --quiet -- index.html; then git add index.html; fi
git commit -m "docs(open-ai-canvas): add installation and operations guide"
```

Only add `index.html` if the generator changed it. Do not use `git add -A`, because that could include `.mirasim/` or temporary render files.

- [ ] **Step 8: Review the final chart diff**

Run:

```bash
git log --oneline origin/master..HEAD
git diff --stat origin/master...HEAD
git status --short
```

Expected: the design-spec commit followed by focused chart commits, all chart files present, no downloaded dependency archives tracked, no temporary YAML files, and no `.mirasim/` changes staged. Report the exact lint/kubeconform results and explicitly state that no live-cluster or image-pull test was performed. Do not push, create a PR, or merge unless the user separately asks.
