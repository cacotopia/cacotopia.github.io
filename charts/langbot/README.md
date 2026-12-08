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
