# LangBot Helm Chart — Design Spec

Date: 2026-12-08
Status: Approved (brainstorming)
Chart location: `charts/langbot/`
Chart name: `langbot`; initial `version: 0.1.0`; `appVersion: "v4.12.0"`

## 1. Background and sources

LangBot is an open-source AI chatbot/agent platform. Upstream ships a
single static manifest, `docker/kubernetes.yaml` (668 lines, branch
`master` of `langbot-app/LangBot`), documented at
<https://langbot.app/docs/en/deploy/langbot/kubernetes>. This chart
templatizes that manifest following the house style of this repository's
existing charts (`omnara-ai`, `openclaw`): component-per-file templates,
`_helpers.tpl`, render-time fail-fast validation, ConfigMap/Secret split,
`ci/test-values.yaml`, and a NOTES.txt.

Upstream components and their upstream defaults:

| Component | Role | Ports | Storage in upstream manifest |
|---|---|---|---|
| `langbot` (Core) | WebUI + webhooks, single active replica | 5300 (web), 2280–2290 (webhooks) | PVC `langbot-data` 10Gi → `/app/data`; PVC `langbot-plugins` 5Gi → `/app/plugins` |
| `langbot-plugin-runtime` | Plugin runtime process | 5400 | PVC `langbot-plugin-runtime-data` 5Gi → `/app/data/plugins`; PVC `langbot-plugin-runtime-state` 5Gi → `/app/data/plugin-runtime` |
| `langbot-box` | Optional sandbox runtime | 5410 | hostPath `/app/data/box` → same path in container; hostPath `/var/run/docker.sock` |

All three containers run the same image (`rockchin/langbot:<tag>`) with
different commands:

- Core: image default entrypoint (no command override).
- Plugin runtime: `uv run --no-sync -m langbot_plugin.cli.__init__ rt`
- Box: `uv run --no-sync -m langbot_plugin.cli.__init__ box`

## 2. Decisions

1. **Box is enabled by default**, matching the upstream manifest's
   all-components deployment. `box.enabled=false` removes the Box
   Deployment, Service, hostPath/docker.sock volumes, and sets
   `BOX__ENABLED=false` on Core automatically. The README and NOTES.txt
   carry the upstream security warning: mounting the node Docker socket
   grants effective node root; deploy Box only on trusted nodes, and use
   `box.nodeSelector`/`box.tolerations` for a dedicated tainted node pool.
2. **Both control-plane tokens are required** (fail-fast at render time)
   unless `secrets.existingSecret` is supplied:
   - `LANGBOT_PLUGIN_RUNTIME_CONTROL_TOKEN`
   - `LANGBOT_BOX_CONTROL_TOKEN` (only required when `box.enabled=true`)

   Each must be 64 lowercase hex characters, i.e. `openssl rand -hex 32`.
   Placeholder values (`REPLACE_ME`, `CHANGE-ME`) are rejected. This
   prevents accidentally shipping unauthenticated WebSocket/RPC control
   planes, which upstream OSS otherwise permits.
3. **Image tag pinning:** `image.tag` empty falls back to
   `Chart.yaml appVersion` (pinned, rollback-safe), same convention as
   the omnara chart. The docs' variant suffixes (`-milvus`, `-seekdb`,
   `-valkey`) are supported simply by setting `image.tag`, e.g.
   `v4.12.0-milvus`; documented in values.yaml comments. All three
   components share one image reference, as upstream does.
4. **Core and plugin runtime are single-replica only.** Upstream states
   the manifest defaults to SQLite + RWO storage and that multiple Cores
   require separate database/identity/runtime planning. Both
   `core.replicaCount > 1` and `pluginRuntime.replicaCount > 1` fail
   rendering with explanatory errors: the runtime mounts two RWO PVCs and
   Core holds one control WebSocket to it. Core and Box keep upstream's
   `strategy: Recreate`; the plugin runtime also uses `Recreate` (a
   deliberate hardening beyond the upstream manifest, which leaves its
   strategy unset) so a surge pod cannot wedge a rollout trying to re-attach
   the same RWO volumes.
5. **No Namespace template.** Helm installs into `--namespace`; the
   upstream manifest's Namespace object is intentionally omitted, as in
   the other charts in this repo.
6. **No bundled database/cache subcharts.** The chart covers exactly the
   three upstream workloads and their four PVCs; externalizing the
   database is future work upstream has not specified for Kubernetes.

## 3. values.yaml structure

```yaml
image:
  repository: "rockchin/langbot"   # full repo, no registry split (Docker Hub)
  tag: ""                          # empty -> Chart.appVersion
  pullPolicy: IfNotPresent         # upstream manifest uses Always; chart pins
imagePullSecrets: []
nameOverride: ""
fullnameOverride: ""

config:
  timezone: "Asia/Shanghai"
  blockingExecutor:
    maxWorkers: "8"
    maxPending: "128"
    maxInflightPerScope: "4"
  skillsRoot: "/app/data/skills"
  boxDockerCpuLimitEnabled: "true"   # BOX__DOCKER__CPU_LIMIT_ENABLED (compose parity)

secrets:
  existingSecret: ""                # when set, chart creates no Secret
  pluginRuntimeControlToken: ""     # openssl rand -hex 32 (64 hex chars)
  boxControlToken: ""               # required only when box.enabled=true

box:
  enabled: true
  hostPath:
    boxRoot: "/app/data/box"        # MUST be identical on node, box, sandboxes
    dockerSocket: "/var/run/docker.sock"
  resources: { requests: { cpu: 100m, memory: 256Mi }, limits: { cpu: 1000m, memory: 1Gi } }
  extraEnv: []
  # Scheduling for a dedicated, tainted sandbox node pool
  nodeSelector: {}
  tolerations: []
  affinity: {}

persistence:
  data:                    { existingClaim: "", storageClass: "", accessMode: ReadWriteOnce, size: 10Gi }
  plugins:                 { existingClaim: "", storageClass: "", accessMode: ReadWriteOnce, size: 5Gi }
  pluginRuntimeData:       { existingClaim: "", storageClass: "", accessMode: ReadWriteOnce, size: 5Gi }
  pluginRuntimeState:      { existingClaim: "", storageClass: "", accessMode: ReadWriteOnce, size: 5Gi }

core:
  replicaCount: 1           # > 1 fails validation (see decision 4)
  resources: { requests: { cpu: 500m, memory: 1Gi }, limits: { cpu: 2000m, memory: 4Gi } }
  extraEnv: []
  nodeSelector: {}
  tolerations: []
  affinity: {}
  securityContext: {}       # container-level only

pluginRuntime:
  replicaCount: 1
  resources: { requests: { cpu: 250m, memory: 512Mi }, limits: { cpu: 1000m, memory: 2Gi } }
  extraEnv: []
  nodeSelector: {}
  tolerations: []
  affinity: {}
  securityContext: {}       # container-level only

# Applied to all three pods. Intentionally empty default: docker.sock +
# hostPath workload; no per-component podSecurityContext keys exist.
podSecurityContext: {}

service:
  type: ClusterIP           # ClusterIP | NodePort | LoadBalancer
  # webhook service ports; rendered as discrete ports, names webhook-2280 ...
  webhookPorts: [2280, 2281, 2282, 2283, 2284, 2285, 2286, 2287, 2288, 2289, 2290]
  nodePorts: {}             # optional explicit nodePort mappings
  annotations: {}

ingress:
  enabled: false
  className: "nginx"
  annotations: {}
  hosts: []                 # required when enabled
  tls: []
```

Resource defaults equal the upstream manifest's requests/limits
verbatim. Probe parameters are also copied verbatim (see section 5).

## 4. Templates

```
charts/langbot/
  Chart.yaml
  values.yaml
  .helmignore
  README.md
  ci/test-values.yaml
  templates/
    _helpers.tpl
    validate.yaml
    configmap.yaml
    secret.yaml
    pvc.yaml
    deployment-core.yaml
    deployment-plugin-runtime.yaml
    deployment-box.yaml
    svc-core.yaml
    svc-plugin-runtime.yaml
    svc-box.yaml
    ingress.yaml
    NOTES.txt
```

### 4.1 `_helpers.tpl`

Standard house-style helpers, prefix `langbot.`:

- `langbot.name`, `langbot.fullname`, `langbot.chart`,
  `langbot.labels`, `langbot.selectorLabels` (same shape as omnara).
- `langbot.image` — `printf "%s:%s" .Values.image.repository (.Values.image.tag | default .Chart.AppVersion)`.
- `langbot.secretName` — `secrets.existingSecret` or
  `<fullname>-control`.
- `langbot.configName` — `<fullname>-config`.
- Claim-name helpers per PVC, honoring each
  `persistence.*.existingClaim`.
- `langbot.isHex64` — regex `^[0-9a-f]{64}$` (lowercase hex, exactly
  64 chars; `openssl rand -hex 32` output).
- `langbot.hasPlaceholder` — same `REPLACE_ME`/`CHANGE-ME` check as
  omnara.
- `langbot.validateValues` — the validation gate (section 6).

All workloads get standard labels plus
`app.kubernetes.io/component: core|plugin-runtime|box`; selector labels
use `selectorLabels` + component, as in omnara.

### 4.2 `configmap.yaml`

Name `<fullname>-config`, data keys (exact upstream env names):

- `TZ`: `config.timezone`
- `PLUGIN__RUNTIME_WS_URL`:
  `ws://<fullname>-plugin-runtime:5400/control/ws` (Service name built
  from chart naming, not hard-coded)
- `SYSTEM__BLOCKING_EXECUTOR__MAX_WORKERS`, `...__MAX_PENDING`,
  `...__MAX_INFLIGHT_PER_SCOPE` from `config.blockingExecutor`
- identical `LANGBOT_BLOCKING_EXECUTOR__*` trio (upstream sets both
  namespaces; the plugin runtime and box only read the
  `LANGBOT_BLOCKING_EXECUTOR_*` ones, Core reads `SYSTEM__*`)
- `BOX__RUNTIME__ENDPOINT`: `ws://<fullname>-box:5410`, only when
  `box.enabled=true`
- `BOX__ENABLED: "false"`, only when `box.enabled=false`

### 4.3 `secret.yaml`

Skipped entirely when `secrets.existingSecret` is set. Otherwise creates
Secret `<fullname>-control`, type Opaque, `stringData`:

- `LANGBOT_PLUGIN_RUNTIME_CONTROL_TOKEN`
- `LANGBOT_BOX_CONTROL_TOKEN` (omitted from the Secret when Box is
  disabled)

Workloads consume the Secret with `envFrom: secretRef` plus the
ConfigMap with `envFrom: configMapRef` (omnara pattern). Kubernetes
treats individual keys referenced by `envFrom` as optional: a key
absent from the Secret is simply skipped (with an event), so Core keeps
one unconditional `envFrom` block regardless of the Box toggle.
Component-specific env vars (ports, `SKILLS__ROOT`,
`LANGBOT_BOX_DATA_DIR`, commands) stay inline `env:` entries.

### 4.4 `pvc.yaml`

Four PVCs, one per upstream claim, each:

- skipped when its `persistence.<name>.existingClaim` is set;
- `storageClassName` rendered only when non-empty;
- access mode and size from values;
- standard labels.

### 4.5 Deployments

**`deployment-core.yaml`** (`<fullname>`)

- `replicas: {{ .Values.core.replicaCount }}`, `strategy: Recreate`.
- Ports `web` 5300, `webhook-start` 2280 (container only exposes the
  range start; the Service exposes the full list).
- envFrom config + secret; inline env: `SKILLS__ROOT`,
  `BOX__DOCKER__CPU_LIMIT_ENABLED`, and the Box token/endpoint entries
  (endpoint comes from ConfigMap; token via envFrom).
- Volumes: `data` (PVC → `/app/data`), `plugins` (PVC → `/app/plugins`).
- Probes verbatim from upstream:
  - startupProbe GET `/healthz:5300`, period 10s, timeout 5s,
    failureThreshold 180 (~30 min legacy-import budget).
  - liveness `/healthz:5300`, initialDelay 60s, period 10s, timeout 5s,
    failureThreshold 3.
  - readiness `/healthz:5300`, initialDelay 30s, period 5s, timeout 3s,
    failureThreshold 3.
- `core.resources`, scheduling fields, security contexts wired.

**`deployment-plugin-runtime.yaml`** (`<fullname>-plugin-runtime`)

- `strategy: Recreate` (hardening beyond upstream; RWO volumes make a
  surge pod unschedulable), `replicas: pluginRuntime.replicaCount`
  (validated to stay 1).
- Command `["uv","run","--no-sync","-m","langbot_plugin.cli.__init__","rt"]`.
- Port `runtime` 5400.
- Volumes: `plugin-data` → `/app/data/plugins`,
  `plugin-runtime-state` → `/app/data/plugin-runtime`.
- Liveness/readiness on `/healthz:5400` with upstream timings
  (liveness initialDelay 30/period 10/timeout 5/failures 3; readiness
  initialDelay 10/period 5/timeout 3/failures 3).

**`deployment-box.yaml`** — whole file behind `box.enabled`.

- `strategy: Recreate`, port `box-rpc` 5410.
- Command `["uv","run","--no-sync","-m","langbot_plugin.cli.__init__","box"]`.
- Inline env `LANGBOT_BOX_DATA_DIR=/app/data/box/runtime` (derived from
  `box.hostPath.boxRoot` + `/runtime`).
- Volumes: `box-root` hostPath (`type: DirectoryOrCreate`),
  `docker-sock` hostPath (`type: Socket`), paths from values. The
  container mount path always equals the node path (the upstream
  three-path identity constraint), enforced by using the same value.
- Liveness `/healthz:5410` (initialDelay 20); readiness
  `/readyz:5410` (initialDelay 10), upstream timings.
- `box.nodeSelector`/`tolerations`/`affinity` for tainted node pools.

### 4.6 Services

- `svc-core.yaml`: `<fullname>`, ports `web` 5300 and one
  `webhook-<port>` entry per `service.webhookPorts` entry. `type` from
  `service.type`; LoadBalancer/NodePort supported via the same Service
  object (upstream's commented alternative Services collapse into one
  configurable Service).
- `svc-plugin-runtime.yaml`: ClusterIP, port 5400.
- `svc-box.yaml`: ClusterIP, port 5410, behind `box.enabled`.

### 4.7 `ingress.yaml`

Behind `ingress.enabled` (default false). Standard
`networking.k8s.io/v1` shape (omnara style without the API/web split:
LangBot is one backend), className, annotations, hosts list, optional
tls. Routes `/` to the core Service port 5300.

### 4.8 `NOTES.txt`

Post-install guidance: token prerequisites, port-forward command
(`kubectl port-forward svc/<fullname> 5300:5300`), Box security warning
with node-pool hints, `BOX__ENABLED=false` behavior when disabled, and
Ingress/DNS next steps.

## 5. Probe and environment parity

Every probe path, port and timing in the chart matches the upstream
manifest values listed above. Every environment variable the manifest
sets is represented: `TZ`, `PLUGIN__RUNTIME_WS_URL`,
`SYSTEM__BLOCKING_EXECUTOR__{MAX_WORKERS,MAX_PENDING,MAX_INFLIGHT_PER_SCOPE}`,
`LANGBOT_BLOCKING_EXECUTOR_{MAX_WORKERS,MAX_PENDING,MAX_INFLIGHT_PER_SCOPE}`,
`BOX__RUNTIME__ENDPOINT`, `LANGBOT_PLUGIN_RUNTIME_CONTROL_TOKEN`,
`LANGBOT_BOX_CONTROL_TOKEN`, `SKILLS__ROOT`, `LANGBOT_BOX_DATA_DIR`,
plus `BOX__ENABLED` (disable case) and
`BOX__DOCKER__CPU_LIMIT_ENABLED` (compose parity). `extraEnv` lists per
component allow further overrides without chart changes.

## 6. Render-time validation (`validate.yaml`)

Produces no manifest; invokes `langbot.validateValues`. Fails with the
full list of problems when:

1. `secrets.existingSecret` empty:
   - plugin runtime token missing, placeholder, or not 64 lowercase hex.
   - Box enabled and box token missing, placeholder, or not 64 hex.
2. `ingress.enabled=true` with empty `ingress.hosts`.
3. `core.replicaCount > 1` (single-Core/SQLite/RWO constraint) or
   `pluginRuntime.replicaCount > 1` (two RWO PVCs, single control WebSocket).
4. Box enabled and `box.hostPath.boxRoot` is empty.
5. Box enabled and `box.hostPath.dockerSocket` is empty.
6. Rendered fullname exceeds 48 characters — derived Service DNS labels
   (`<fullname>-plugin-runtime`, suffix length 15) would cross the 63-char
   RFC 1123 label limit.
7. Any of the four `persistence.*` blocks is null/absent — a friendly
   error replaces the Go nil-pointer panic that the PVC template would
   otherwise raise.
8. `service.type` outside ClusterIP/NodePort/LoadBalancer; a
   `service.webhookPorts` entry that is non-numeric, out of 1–65535,
   equal to 5300, or duplicated; under NodePort, a `service.nodePorts`
   value outside 30000–32767 or duplicated.

With `existingSecret` set, token checks are skipped (the external owner
is responsible), matching omnara's precedent.

## 7. CI and verification

- `ci/test-values.yaml`: two valid distinct 64-hex tokens; enables
  Ingress with a test host; keeps Box enabled so every template branch
  renders in CI. A second local render pass (documented in README, not
  required by the workflow) covers `box.enabled=false`.
- Verification commands, matching `.github/workflows/chart-ci.yml`
  (Helm 3.22.1, kube-version 1.32.0):
  - `helm lint charts/langbot`
  - `helm template langbot-ci charts/langbot -f charts/langbot/ci/test-values.yaml --kube-version 1.32.0 | kubeconform -kubernetes-version 1.32.0 -ignore-missing-schemas -summary`
  - negative tests: render with a bad token, with `core.replicaCount: 2`,
    and with Ingress enabled but no hosts — each must fail with a
    validation message.
- README covers: prerequisites, token generation, Box security model and
  e2b alternative, hostPath path-identity constraint, image suffix tags,
  values reference, and upgrade notes. Chart.yaml carries
  `kubeVersion: ">=1.27-0"`, home/icon/sources/maintainers/keywords in
  the omnara style; icon uses the LangBot logo URL from the docs site
  (`https://langbot.app/docs/langbot-logo.png`).

## 8. Explicit non-goals (YAGNI)

- No HPA, PDB, NetworkPolicy, ServiceMonitor in v0.1.0 — the workloads
  are singletons with Recreate semantics; these can be added when
  upstream supports multi-Core.
- No init/migration Jobs — upstream manifest has none; Core's
  startupProbe window covers legacy import.
- No subchart dependencies (no PostgreSQL/Redis bundled).
- No `lookup`-based generated secrets — tokens are explicit inputs.
- No per-container `box.securityContext` knob — the Box container's
  docker.sock + hostPath mounts are already node-root-equivalent, so a
  security-context toggle adds surface without a real isolation boundary;
  pod-level `podSecurityContext` still applies to all three workloads.
