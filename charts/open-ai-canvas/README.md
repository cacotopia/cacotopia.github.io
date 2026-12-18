# Open AI Canvas Helm Chart

Deploys [Open AI Canvas / 影策](https://github.com/ddcat-ai/open-ai-canvas) on Kubernetes. This chart version is `0.1.0` and pins upstream application version **`1.9.2`**; the default image tag is `1.9.2`, without the leading `v` used by the upstream Git release.

| Component | Kubernetes resource | Port and data |
| --- | --- | --- |
| Web UI and reverse proxy | Deployment and ClusterIP Service | HTTP `3000` |
| Backend API | Deployment and ClusterIP Service | HTTP `8080`; persistent `/data` |
| Yingce Agent | Optional Deployment and ClusterIP Service | HTTP `8081`; memory-backed `/tmp` |
| Schema migration | Hash-named Job | Runs `migrate-schema up`; no `/data` mount |
| PostgreSQL / Redis | Optional Bitnami subcharts | Enabled by default; external services are supported |

Only the web Service is intended for public exposure. The backend and Agent remain cluster-internal, although the Agent also connects to the backend's ephemeral Pod-IP callback bridge.

## Prerequisites

- Kubernetes **1.27 or newer**, as enforced by `kubeVersion`.
- Helm **3.12 or newer**. Local development and verification used Helm **3.22.1**.
- A StorageClass for the backend data and bundled database volumes, or explicit storage classes / existing claims.
- Enough CPU, memory, disk, and network capacity for database workloads, media processing, and the optional Node Agent. The requests and limits in `values.yaml` are starting points, not a production capacity recommendation.

## Quick start

Generate distinct random values for PostgreSQL, Redis, and the shared Agent token:

```bash
openssl rand -hex 24   # PostgreSQL password
openssl rand -hex 24   # Redis password
openssl rand -hex 32   # 64-character Agent token
```

Store them in a password manager or a local values file that is not committed. A minimal public-Ingress example is:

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

From the repository root, build the locked dependencies and install or upgrade:

```bash
helm dependency build charts/open-ai-canvas
# Alternatively, refresh dependencies:
# helm dependency update charts/open-ai-canvas

helm upgrade --install open-ai-canvas charts/open-ai-canvas \
  --namespace canvas --create-namespace \
  --values values-canvas.yaml
```

Do not commit a real values file containing credentials. Registration is **disabled by default**. Set `config.registrationEnabled=true` only when intentional public account creation is acceptable. `config.corsOrigins` is a comma-separated list of explicit origins; do not use `"*"` with production credentials.

The install NOTES print the exact release-specific web Service and migration Job names. With the default ClusterIP Service, use the printed `kubectl port-forward` command to open the UI locally.

## PostgreSQL, Redis, and Secrets

### Direct external connection URLs

Disable either bundled subchart when using an external service. With `secrets.existingSecret` empty, `secrets.databaseUrl` is required when PostgreSQL is disabled and `secrets.redisUrl` is required when Redis is disabled:

```yaml
postgresql:
  enabled: false
redis:
  enabled: false

secrets:
  databaseUrl: "postgresql://<db-user>:<db-password>@postgres.example.com:5432/open_ai_canvas?sslmode=require"
  redisUrl: "rediss://:<redis-password>@redis.example.com:6380/0"
  agentToken: "<generated-agent-token>"
```

Use the TLS mode required by your database provider, such as `sslmode=require` or `sslmode=verify-full`. External URLs are used verbatim, so percent-encode reserved characters in usernames and passwords yourself. By contrast, URLs generated for the bundled subcharts automatically escape the PostgreSQL username, password, and database name and the Redis password.

Do not set `secrets.databaseUrl` while `postgresql.enabled=true`, or `secrets.redisUrl` while `redis.enabled=true`; configure the corresponding subchart authentication instead. While the chart generates bundled URLs, unsupported configurations that make the actual endpoint or credentials ambiguous, such as subchart `auth.existingSecret`, replicated architectures, or bundled TLS, fail rendering with directions to use a complete external URL.

### Externally managed Secret

For External Secrets, Sealed Secrets, or another secret manager, set:

```yaml
postgresql:
  enabled: false
redis:
  enabled: false

secrets:
  existingSecret: canvas-runtime-secrets
```

The external Secret must contain:

- `DATABASE_URL`;
- `REDIS_URL`;
- `YINGCE_AGENT_TOKEN` whenever the in-cluster or external Agent is configured.

`secrets.existingSecret` must be a valid Kubernetes Secret name: a lowercase RFC 1123 DNS subdomain of at most 253 characters, with dot-separated labels of at most 63 characters. Dotted names such as `canvas.runtime.database` are valid; uppercase, underscores, leading/trailing/double dots, overlong labels, and names over 253 characters are rejected. It is mutually exclusive with direct `secrets.databaseUrl`, `secrets.redisUrl`, and `secrets.agentToken`. In this mode the parent chart renders no managed Secret. Parent-chart templates perform no `lookup` of `secrets.existingSecret` and need no permission to read its contents; they also do **not** validate or inspect that Secret's contents. The Secret owner is responsible for complete, correct values. This clarification is limited to the parent chart: if either Bitnami database subchart remains enabled, that subchart's own password-management lookup behavior may still occur and may require Secret-read permission. Disable the corresponding subchart when using an external database or Redis.

If `existingSecret` is used while either bundled subchart remains enabled, the externally supplied URL must match that subchart's Service, database, and credentials. The chart does not derive or reconcile the external URL, and the subchart still needs a workable authentication configuration.

### Agent token rules and rotation

A direct `secrets.agentToken` must contain at least **32 printable, non-whitespace ASCII characters**, from `!` through `~` (`U+0021` through `U+007E`). It cannot contain spaces, tabs, line breaks, or non-ASCII text. `openssl rand -hex 32` produces a valid 64-character token.

The whitespace rule matters because the Go backend trims the token before sending it, while the Node Agent compares the raw string and counts UTF-16 code units. An invisible trailing newline or surrounding space can therefore make the two sides disagree even if the visible token is correct.

For an external Secret, `YINGCE_AGENT_TOKEN` must be **exactly** the shared token, with no surrounding whitespace or trailing newline. Helm cannot apply the direct-token validation to that value.

Changing an external Secret does not automatically roll the backend or Agent. After rotating it:

1. Restart the backend and the in-cluster Agent **together**, if present.
2. Restart any externally hosted Agent with the same new token.
3. Confirm both sides use the new value; running Pods retain their old environment variable until restarted.

The `checksum/secret` pod annotation covers only the chart-managed Secret, not `existingSecret` contents. When an in-cluster or external Agent is configured, `YINGCE_AGENT_TOKEN` is included in that managed Secret, so changing a direct `secrets.agentToken` updates the checksum and rolls the backend; it also rolls the in-cluster Agent when `agent.enabled=true`. In embedded mode (`agent.enabled=false` and `agent.externalURL=""`), no Agent token is rendered or used. Changing an unused `secrets.agentToken` then leaves the Secret checksum unchanged and does not roll workloads.

### Bundled database host names

While the parent chart generates bundled URLs, empty `postgresql.host` and `redis.host` derive Service names from the subchart's `nameOverride` or `fullnameOverride`. PostgreSQL standalone uses its fullname directly. Redis appends `-master` **after** the common fullname is truncated to 63 characters and does not truncate the final Service name again. The usual defaults are `<release>-postgresql` and `<release>-redis-master`. Each derived PostgreSQL name and final Redis `<fullname>-master` name must be a lowercase RFC 1123 label of at most 63 characters; dots, underscores, uppercase characters, and overlong results from overrides or long release names fail rendering. In particular, a Redis fullname must leave room for the seven-character `-master` suffix. These local-name checks also run when `postgresql.host` or `redis.host` is explicit, because invalid local overrides would make the subchart's own resources invalid.

The common subchart namespace defaults to `.Release.Namespace`. If `postgresql.namespaceOverride` is non-empty and differs from the release namespace, an empty `postgresql.host` fails: an unqualified inferred hostname would be resolved from the backend's namespace rather than the overridden database namespace. Unset the override, set it to the release namespace, or set `postgresql.host` to an explicit cross-namespace FQDN such as `<service>.<namespace>.svc.cluster.local`. Redis applies the same rule to `redis.namespaceOverride` and `redis.host`. The chart does not automatically generate cross-namespace FQDNs. An explicit host otherwise remains the escape hatch for connecting through another Service hostname.

The generated URLs use `postgresql.primary.service.ports.postgresql` (default `5432`) and `redis.master.service.ports.redis` (default `6379`).

## Agent modes

### In-cluster Agent (default)

`agent.enabled=true` deploys one Agent and sets the backend's `YINGCE_AGENT_URL` to `http://<fullname>-agent:8081`. The backend also advertises its Pod IP through `YINGCE_AGENT_BRIDGE_HOST=$(POD_IP)` for the Agent's temporary callback bridge. The bridge uses an ephemeral backend port; it is not exposed through the backend Service.

The Agent Pod has a fixed 90-second termination grace period to cover the upstream maximum 60-second kill grace plus cleanup, including an `agent.extraEnv` kill-grace override.

### External Agent

To use an Agent outside this release:

```yaml
agent:
  enabled: false
  externalURL: "http://agent.example.com:8081"

secrets:
  # Omit this when using secrets.existingSecret; provide the token there instead.
  agentToken: "<shared-token>"
```

The URL must be an absolute `http://` or `https://` URL with a host, and `agent.externalURL` must be empty when `agent.enabled=true`. The external Agent must be able to reach the backend Pod network and its ephemeral bridge port. Set `agent.bridgeHost` if the default backend Pod IP is not reachable from the external Agent.

### Embedded runtime

To use the backend's embedded runtime instead of a remote Agent:

```yaml
agent:
  enabled: false
  externalURL: ""
```

In this mode the chart omits `YINGCE_AGENT_URL`, `YINGCE_AGENT_BRIDGE_HOST`, and `YINGCE_AGENT_TOKEN` from the backend, and no Agent token is required or rendered.

When `agent.enabled=true`, runtime values are validated as integers within these ranges:

| Value | Allowed range |
| --- | --- |
| `agent.maxSessions`, `agent.sessionCap` | `1`–`64` |
| `agent.nodeMemoryMB` | `1`–`8192` |
| `agent.maxQueue` | `1`–`1024` |
| `agent.queueTimeoutSeconds` | `1`–`600` |
| `agent.bodyTimeoutSeconds` | `1`–`300` |
| `agent.killGraceSeconds` | `1`–`60` |
| `agent.orphanTTLSeconds` | `1`–`604800` |

The `agent.tmpfs.sizeLimit` must be a valid Kubernetes quantity. Unused Agent runtime settings are not range-validated when `agent.enabled=false` and no in-cluster Agent is created.

## Advanced configuration

`backend.extraEnv` and `backend.extraEnvFrom` expose OIDC, object storage, proxy, payment, and other upstream settings without a dedicated values block for each one. For example, using variable names supported by your upstream v1.9.2 configuration:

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

Use `backend.extraEnvFrom` for a Secret containing several environment variables. `backend.extraEnv` must be a list. Its entries are appended after the chart-managed backend environment and can override other managed variables, but `DATABASE_URL` and `CANVAS_DATABASE_DRIVER` are unsupported there and fail rendering. Those two settings must remain consistent with the migration Job, database-wait init container, and migration verification; configure the target through `secrets.databaseUrl`, `secrets.existingSecret`, or the bundled `postgresql.*` values instead.

Changing a Secret referenced by `extraEnv`, `extraEnvFrom`, or `existingSecret` does not itself change the pod template and does not automatically roll the workload; use a Secret-aware rollout controller or restart the affected Pods.

Private model and MCP upstream access is restricted by default. Review `config.allowPrivateUpstreams`, and use `config.allowedPrivateUpstreamHosts` and `config.mcpAllowedPrivateHosts` only for explicitly trusted hosts. These allowlists contain exact hostnames only: no URL scheme, port, or path.

## Ingress, WebSockets, SSE, and uploads

The upstream web Nginx configuration already includes proxy handling for realtime WebSockets, task/event SSE streams, and large API uploads. The chart replaces only the upstream `backend:8080` Service hostname and preserves those proxy settings. Configure the Ingress controller's request-size and timeout limits for your deployment.

For ingress-nginx, useful starting annotations are:

```yaml
ingress:
  enabled: true
  className: nginx
  annotations:
    nginx.ingress.kubernetes.io/proxy-body-size: "1024m"
    nginx.ingress.kubernetes.io/proxy-read-timeout: "3600"
    nginx.ingress.kubernetes.io/proxy-send-timeout: "3600"
  hosts:
    - canvas.example.com
  tls:
    - hosts:
        - canvas.example.com
      secretName: canvas-tls
```

Annotation keys and values must be strings, so quote numeric and boolean-looking values. These annotations are ingress-nginx-specific, not universal Ingress semantics. Other controllers have equivalent settings.

TLS may terminate at the Ingress controller or at an external load balancer. Even when TLS is terminated outside this Ingress, set `config.publicBaseURL` and `config.corsOrigins` to the exact public HTTPS origin so generated media URLs and browser origin checks remain correct.

## Persistence and backup

The backend stores uploaded media, backups, and the settings key in `/data`. The settings key protects sensitive configuration; losing it can make restored database secrets unreadable. Back up `/data` together with PostgreSQL and protect the backup copies as sensitive data.

Default backend storage is:

```yaml
persistence:
  data:
    enabled: true
    existingClaim: ""
    storageClass: ""
    accessMode: ReadWriteOnce
    size: 10Gi
```

- `enabled=true` with empty `existingClaim` creates `<fullname>-data`.
- `existingClaim` uses an existing PVC and skips creation.
- `storageClass=""` uses the cluster's default StorageClass.
- `enabled=false` mounts an ephemeral `emptyDir` at `/data`, suitable only for testing; data is lost when the Pod is replaced.

The backend runs as UID/GID `1000` with `fsGroup: 1000`. Verify that the StorageClass and volume permissions allow that user to write a fresh volume. The backend is limited to exactly one replica and uses `Recreate` because `/data` is local and the Agent bridge is Pod-specific. Its default 660-second termination grace period provides 60 seconds above the configured 10-minute shutdown timeout for backend drain headroom. It is not a migration-verification timeout and does not bound the init containers' migration wait loop. The Deployment's `progressDeadlineSeconds: 3600` is a rollout progress deadline, not termination grace.

PostgreSQL and Redis persistence are controlled by `postgresql.primary.persistence` and `redis.master.persistence`; both default to enabled with `8Gi` volumes. Redis is configured with AOF enabled (`appendonly yes`) and RDB disabled (`save ""`) to match upstream durability settings. Test PostgreSQL, Redis where relevant, and `/data` restores before relying on your backup procedure. Back up before upgrades, uninstall, or manual claim deletion, and review the StorageClass reclaim policy.

## Migrations and upgrades

The backend starts with `CANVAS_AUTO_MIGRATE=false`. Schema changes are applied explicitly:

1. The migration Job's `wait-for-database` init container runs `migrate-schema status` until PostgreSQL is reachable, retrying every five seconds.
2. The main migration container runs `migrate-schema up`.
3. The backend's `wait-for-migration` init container runs `migrate-schema verify` until the schema is current. Only then does the main backend start.

The Job is named `<fullname>-migrate-<10-lowercase-hex-characters>`. Its hash is derived from the release revision, chart and backend image, migration settings, ServiceAccount, pull Secrets, scheduling settings, and the database Secret reference. It contains no raw database URL or password. This deterministic, content-sensitive naming is GitOps-friendly and avoids changing a Job's immutable Pod template in place. An ordinary `helm upgrade` increments the release revision, so it normally produces a new Job name even when other inputs are unchanged.

With `helm template`-based GitOps and a fixed release revision, changing the data in a same-name external Secret, or changing the database target, does **not** necessarily change the Job hash: the hash includes the Secret reference, not the Secret contents or raw connection target. Changing any `migrate.*` setting changes the hash, as do the image and other inputs listed above. To rerun migrations after a Job has completed in this situation, export its logs and status if needed, delete the old Job, and then trigger the GitOps sync/reapply (or otherwise reapply the manifest) so Helm recreates it. For example, after reviewing and saving the logs:

```sh
kubectl delete job <fullname>-migrate-<hash> -n <namespace>
```

Deleting the completed Job does not delete the external Secret or print any credential. If the Job still exists but is being replaced by a hash change, export logs before the old Job is removed.

With the default `migrate.ttlSecondsAfterFinished: null`, Kubernetes does not TTL-delete the current Job, so it remains inspectable after completion or failure unless manually deleted. Long-term retention across upgrades is not guaranteed: a later Helm upgrade can remove an old hash-named Job that is absent from the new manifest, and uninstall deletes release resources. Export Job logs and status before a later upgrade if you need to retain them.

To opt into Kubernetes TTL cleanup:

```yaml
migrate:
  ttlSecondsAfterFinished: 86400
```

`migrate.backoffLimit` defaults to `3`, and `migrate.activeDeadlineSeconds` defaults to `1800`; the deadline also bounds database waiting. Review upstream release notes and back up both PostgreSQL and `/data` before upgrading. Chart version `0.1.0` and application version `1.9.2` are independent: a chart-only upgrade does not necessarily change the application image.

Additional upgrade cautions:

- **Migrations can run while old backend Pods serve.** The migration Job is an ordinary Job, not a pre-upgrade Helm hook, and it may be applied while the previous backend pods are still running. Review upstream migration backward compatibility with the old application version; for incompatible changes, use a maintenance window and stop or quiesce old traffic before applying the migration.
- **Bundled PostgreSQL credentials are initialization settings.** `postgresql.auth.username`, `postgresql.auth.database`, and `postgresql.auth.password` effectively configure first-install database/role initialization. Changing them in Helm against an existing PVC does not reliably rename the database/role or change its password; the pinned Bitnami chart's password-update Job is disabled by default. Follow the upstream/database role, database, and password rotation procedure, then update the matching connection URL or external Secret consistently so the application and migration Job use the new target.
- **Web assets are Pod-local.** The web release is copied into a per-backend-Pod `emptyDir`, and each web Nginx Pod keeps its HTML on its own container filesystem; there is no shared web volume. Replacing backend or web Pods during an upgrade can remove the previous hashed JavaScript/CSS chunks. Long-lived browser tabs may therefore see temporary `404` responses for old chunks after a rollout and should reload. Plan a maintenance window if this interruption is unacceptable.

## Images and registry mirrors

The application images are:

- `images.web.repository`, default `ghcr.io/ddcat-ai/open-ai-canvas-web`;
- `images.backend.repository`, default `ghcr.io/ddcat-ai/open-ai-canvas-backend`;
- `images.agent.repository`, default `ghcr.io/ddcat-ai/open-ai-canvas-yingce-agent`.

Each has a matching `images.<component>.tag`. An empty tag falls back to `Chart.yaml` appVersion. `images.pullPolicy` defaults to `IfNotPresent`, and `imagePullSecrets` can supply registry credentials to application and migration Pods.

The pinned dependencies are:

| Subchart | Chart version | Application version |
| --- | --- | --- |
| Bitnami PostgreSQL | `16.7.27` | `17.6.0` |
| Bitnami Redis | `20.13.4` | `7.4.3` |

Their `image.registry`, `image.repository`, and `image.tag` values can be overridden for a private registry or a validated mirror/digest tag. Database image availability and specific Bitnami tag retention were not verified from this chart's development environment; confirm that your registry can serve the selected images before installation.

## Values overview

See [`values.yaml`](values.yaml) for every default and inline comment.

| Key | Purpose |
| --- | --- |
| `nameOverride`, `fullnameOverride` | Application resource naming; rendered fullname must be at most 40 characters |
| `images.*`, `imagePullSecrets` | Application repositories, tags, pull policy, and registry credentials |
| `serviceAccount.*` | Create or reuse the ServiceAccount and optional annotations |
| `config.*` | Public URL, CORS, registration, private-upstream hosts, provider plugins, concurrency, shutdown, and logging |
| `secrets.*` | Direct database/Redis URLs and Agent token, or one externally managed Secret |
| `postgresql.*` / `redis.*` | Bundled subchart enablement, credentials, host/port overrides, and persistence |
| `persistence.data.*` | Backend `/data` PVC, existing claim, storage class, access mode, and size |
| `migrate.*` | Retries, active deadline, TTL, and migration resources |
| `web.*` | Replicas, Service type/nodePort/annotations, resources, and extra environment |
| `backend.*` | Singleton backend, graceful shutdown, resources, and advanced environment |
| `agent.*` | Mode, external URL, bridge host, runtime limits, tmpfs, resources, and extra environment |
| `nodeSelector`, `tolerations`, `affinity` | Scheduling for application and migration Pods |
| `ingress.*` | Enablement, class, string annotations, validated hosts, and TLS |

## Verification scope

The chart's CI configuration runs `helm lint` and renders with Kubernetes `1.32.0` schemas for `kubeconform`. Local verification for the initial chart also covers external Secret mode, direct external PostgreSQL/Redis URLs, external and embedded Agent modes, URL escaping for reserved credential characters, Ingress and NodePort rendering, and representative fail-fast validation for malformed values.

No live Kubernetes cluster was available during this work. Therefore, no live-cluster installation, database migration, container image pull, or browser end-to-end test is claimed. Successful rendering and schema validation do not verify upstream runtime behavior, image availability, backup restorability, or Ingress-controller-specific streaming behavior.
