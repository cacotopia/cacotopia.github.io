# new-api Helm Chart

Helm chart for deploying [New API](https://github.com/QuantumNous/new-api) on Kubernetes.

## Prerequisites

- Kubernetes >= 1.23
- Helm >= 3.8
- For production: an external PostgreSQL (recommended) or MySQL database
- Optional: a Redis-compatible endpoint exposing a **single** address (Redis
  Cluster/Sentinel node lists are not parsed by the application; use a proxy
  or managed service)

## Installing from the chart repository

```bash
helm repo add cacotopia https://cacotopia.github.io/charts
helm repo update
helm install new-api cacotopia/new-api --namespace new-api --create-namespace
```

The default values start a single replica using SQLite on an ephemeral
`emptyDir` with Redis disabled — suitable only for evaluation.

## Common deployments

### 1. External PostgreSQL + Redis (recommended production setup)

```yaml
# values-prod.yaml
replicaCount: 2

database:
  type: postgresql
  host: postgres.database.svc.cluster.local
  port: 5432
  name: new-api
  username: newapi

redis:
  host: redis.database.svc.cluster.local

auth:
  databasePassword: "replace-with-db-password"
  redisPassword: "replace-with-redis-password"
  # openssl rand -hex 32
  sessionSecret: "replace-with-64-hex-chars"
  cryptoSecret: "replace-with-64-hex-chars"

dataVolume:
  enabled: true
  size: 10Gi
logsVolume:
  enabled: true
  type: pvc
  size: 5Gi
```

```bash
helm install new-api cacotopia/new-api -f values-prod.yaml -n new-api --create-namespace
```

The chart creates a Secret containing the full `SQL_DSN`,
`REDIS_CONN_STRING`, `SESSION_SECRET` and `CRYPTO_SECRET` values. Passwords
are URL-encoded when the DSN/URI is built, so special characters are safe.

### 2. Bring your own Secret

Set `auth.existingSecret` to manage credentials outside Helm (External Secrets,
Sealed Secrets, Vault, …). The Secret must contain the keys for every feature
you enable — the key names default to the upstream environment variables:

| Key in Secret        | Required when                                  |
|----------------------|------------------------------------------------|
| `SQL_DSN`            | `database.host` is set                         |
| `LOG_SQL_DSN`        | `database.logDsn` is set                       |
| `REDIS_CONN_STRING`  | `redis.host` is set                            |
| `SESSION_SECRET`     | using an existing Secret (or `auth.sessionSecret`) |
| `CRYPTO_SECRET`      | using an existing Secret (or `auth.cryptoSecret`) |

Key names can be remapped via `auth.secretKeys`.

### 3. Multi-replica / cluster topology

Render-time validation enforces the upstream cluster rules:

- `replicaCount > 1` requires an external database — SQLite lives on each
  pod's own volume, so replicas would otherwise hold independent databases;
- a shared `SESSION_SECRET` is required (each process otherwise generates a
  random one at startup, invalidating sessions across pods);
- the placeholder value `random_string` is rejected — the upstream
  application itself refuses to start with it.

For a master/slave topology set `nodeType: slave` and `frontendBaseUrl` on
the secondary release. All nodes must point at the same database; see the
upstream [Cluster Deployment guide](https://docs.newapi.ai/en/docs/installation/deployment-method)
for the semantics of shared vs per-node Redis.

### 4. Ingress, HPA and NetworkPolicy

All three are opt-in:

```yaml
ingress:
  enabled: true
  className: nginx
  hosts:
    - host: newapi.example.com
      paths:
        - path: /
          pathType: Prefix
  tls:
    - secretName: newapi-tls
      hosts: [newapi.example.com]

autoscaling:
  enabled: true
  minReplicas: 2
  maxReplicas: 6
  targetCPUUtilizationPercentage: 70

networkPolicy:
  enabled: true
  ingressControllerNamespace: ingress-nginx
```

The NetworkPolicy restricts inbound traffic to the ingress-controller
namespace and same-namespace pods. Egress stays open because the relay
feature calls arbitrary upstream LLM APIs.

## Configuration reference

| Key | Default | Description |
|-----|---------|-------------|
| `image.registry` | `""` | Private registry prefix; empty means Docker Hub |
| `image.repository` | `calciumion/new-api` | Image repository |
| `image.tag` | `""` | Image tag; empty falls back to `Chart.appVersion` |
| `replicaCount` | `1` | Pod replicas; >1 enforces external DB + session secret |
| `nodeType` | `""` | `master`/`slave` (`NODE_TYPE`); empty uses the upstream default |
| `frontendBaseUrl` | `""` | `FRONTEND_BASE_URL` for slave nodes |
| `auth.existingSecret` | `""` | Use an externally managed Secret instead of creating one |
| `auth.sessionSecret` | `""` | Inline `SESSION_SECRET` |
| `auth.cryptoSecret` | `""` | Inline `CRYPTO_SECRET`; upstream falls back to `SESSION_SECRET` |
| `auth.databasePassword` | `""` | Inline DB password, encoded into `SQL_DSN` |
| `auth.redisPassword` | `""` | Inline Redis password |
| `database.type` | `postgresql` | `postgresql`, `mysql`, or `""` for SQLite |
| `database.host` | `""` | Empty disables `SQL_DSN` (SQLite mode) |
| `database.port` | `5432` | `5432` PostgreSQL / `3306` MySQL |
| `database.name` | `new-api` | Database/schema name |
| `database.username` | `""` | Database user |
| `database.logDsn` | `""` | Optional separate `LOG_SQL_DSN` for the log table |
| `redis.host` | `""` | Empty disables Redis (supported upstream); a set-but-unreachable host makes the app exit |
| `redis.port` / `redis.db` | `6379` / `0` | Redis endpoint and DB index (0–15) |
| `redis.poolSize` | `""` | `REDIS_POOL_SIZE`, upstream default 10 |
| `env.TZ` | `Asia/Shanghai` | Time zone |
| `env.ERROR_LOG_ENABLED` | `"true"` | Persist error logs for the frontend |
| `env.BATCH_UPDATE_ENABLED` | `"true"` | Batch database updates |
| `extraEnv` | `[]` | Raw extra env vars (any variable from the upstream env-var reference) |
| `extraEnvFrom` | `[]` | Extra envFrom sources |
| `service.type` | `ClusterIP` | `ClusterIP` / `NodePort` / `LoadBalancer` |
| `service.port` | `3000` | Service port (container always listens on 3000) |
| `podSecurityContext` | fsGroup 1000 | Volume ownership for the non-root UID |
| `securityContext` | non-root, read-only rootfs, drop ALL caps | Container hardening |
| `probePath` | `/api/status` | Only unauthenticated health endpoint upstream |
| `startupProbe.enabled` | `true` | Gates liveness/readiness during slow starts |
| `gracefulShutdown.enabled` | `true` | preStop sleep + 60s termination grace period for draining SSE streams |
| `dataVolume.enabled` | `false` | Persist `/data`; false means ephemeral `emptyDir` |
| `dataVolume.existingPvc` | `""` | Bind a pre-created PVC instead of a volumeClaimTemplate |
| `logsVolume.enabled` | `false` | Persist `/app/logs`; false logs to stdout only |
| `logsVolume.type` | `pvc` | `pvc` / `emptyDir` / `hostPath` |
| `podDisruptionBudget.enabled` | `false` | PDB; defaults to `maxUnavailable: 1` so single-replica drains still work |
| `autoscaling.enabled` | `false` | HPA; when enabled `replicaCount` is ignored |
| `networkPolicy.enabled` | `false` | Restricts ingress to the ingress namespace and local pods |
| `ingress.enabled` | `false` | Standard networking.k8s.io/v1 Ingress |

## Notes and behavior details

- **Why a StatefulSet?** It gives each replica stable PVCs for `/data` and
  `/app/logs`. With an external database the workload itself is stateless;
  `podManagementPolicy: Parallel` ensures fast rollouts. A soft
  hostname anti-affinity is added automatically for multi-replica releases
  unless `affinity` is overridden.
- **Health probes** all use `/api/status`. The DB-aware
  `/api/status/test` endpoint requires admin authentication and cannot be
  used by kubelet probes; `/api/status` therefore does not report database
  failures. External database/Redis outages surface through logs and
  application-level errors instead.
- **Redis is optional.** Upstream runs without it (rate limits stay in pod
  memory); the chart only renders `REDIS_CONN_STRING` when `redis.host` is
  set, because a non-empty but unreachable URI makes the container exit at
  startup.
- **Logging.** With `logsVolume.enabled=false` the chart passes
  `--log-dir ""`, which disables file logging and keeps stdout/stderr only.
  The upstream default `./logs` would otherwise write inside `/data`.
- **Uninstall.** `helm uninstall` removes chart resources but does not delete
  PVCs created by volumeClaimTemplates or any external database data.

## Troubleshooting

```bash
kubectl -n new-api get pods -l app.kubernetes.io/name=new-api
kubectl -n new-api describe pod -l app.kubernetes.io/name=new-api
kubectl -n new-api logs -l app.kubernetes.io/name=new-api
```

- `CreateContainerConfigError` with an existing Secret: the Secret is missing
  one of the keys listed in the table above for an enabled feature.
- Pod exits with `Redis ping test failed`: `redis.host` is set but the
  endpoint is unreachable or the password is wrong.
- Render error `new-api chart value validation failed`: the message lists
  every offending value; multi-replica and PDB constraints are enforced
  before anything is sent to the cluster.
