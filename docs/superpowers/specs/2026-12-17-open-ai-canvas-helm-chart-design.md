# Open AI Canvas Helm Chart — Design Spec

## 1. Background and sources

Open AI Canvas (影策) is an AI film and short-drama creation platform. The upstream repository is <https://github.com/ddcat-ai/open-ai-canvas>. It has no Helm chart or Kubernetes manifests.

This design is derived from the upstream `v1.9.2` release, its production Compose file, Dockerfiles, Nginx configuration, entrypoint scripts, environment example, and backend source. The chart follows the conventions of this repository, especially `langbot`, `omnara-ai`, and the optional Bitnami dependencies in `postiz-app`.

The chart name is `open-ai-canvas`. It starts at version `0.1.0` and uses `appVersion: "1.9.2"`. Upstream's Git release is `v1.9.2`, but its publish workflow strips the leading `v` from image tags, so the default image tag is exactly `1.9.2`.

## 2. Decisions

1. **Production data topology:** PostgreSQL and Redis are the supported database/cache modes. They are installed through optional Bitnami subcharts by default and can be replaced by external services.
2. **Agent included:** `yingce-agent` is enabled by default. It can be disabled, or the backend can use an external agent URL.
3. **No shared web PVC:** an init container copies `/opt/canvas-release` from the web image into a backend-local `emptyDir`. The backend reads `/srv/web/index.html` without requiring RWX storage or same-node scheduling with Nginx.
4. **One backend:** backend replica count is validated as exactly one in v1. `/data` contains local media, backups, and the settings key; the agent bridge also identifies one backend Pod.
5. **Explicit migrations:** the backend starts with `CANVAS_AUTO_MIGRATE=false`. A content-hash-named Job waits for database reachability and then runs `migrate-schema up`; the backend's migration-wait init container runs `migrate-schema verify` until the schema is current.
6. **Secrets fail fast:** directly supplied database URLs, Redis URLs, and agent tokens are required in the applicable modes unless `secrets.existingSecret` is set. The chart does not generate credentials with non-idempotent random functions.
7. **Cluster-internal backend:** only the web Service is normally exposed. Ingress is optional and disabled by default.
8. **No host integration:** the host updater socket, Docker socket, hostPath mounts, privileged containers, and host networking are not used.

## 3. Values interface

The following is the intended public values surface. Defaults shown as empty strings mean that the chart either omits the environment variable or derives it as described below.

```yaml
nameOverride: ""
fullnameOverride: ""
imagePullSecrets: []

images:
  pullPolicy: IfNotPresent
  web:
    repository: ghcr.io/ddcat-ai/open-ai-canvas-web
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
  publicBaseURL: ""
  corsOrigins: "http://localhost:3000"
  registrationEnabled: false
  allowPrivateUpstreams: false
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
  # When set, no chart-managed Secret is rendered. This Secret must contain
  # DATABASE_URL, REDIS_URL, and YINGCE_AGENT_TOKEN as applicable.
  existingSecret: ""
  # Used when postgresql.enabled=false and existingSecret is empty.
  databaseUrl: ""
  # Used when redis.enabled=false and existingSecret is empty.
  redisUrl: ""
  # Used by the in-cluster agent, or by backend when an external agent is used.
  agentToken: ""

postgresql:
  enabled: true
  # Empty derives the host from subchart naming. Set it for another Service.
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
  # Empty derives the master host from subchart naming. Set it for another Service.
  host: ""
  architecture: standalone
  auth:
    password: ""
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
    enabled: true
    existingClaim: ""
    storageClass: ""
    accessMode: ReadWriteOnce
    size: 10Gi

migrate:
  backoffLimit: 3
  activeDeadlineSeconds: 1800
  # Null omits ttlSecondsAfterFinished; the current Job remains inspectable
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
  # Must remain exactly 1 in v1.
  replicaCount: 1
  terminationGracePeriodSeconds: 660
  resources:
    requests:
      cpu: 250m
      memory: 512Mi
    limits:
      cpu: "2"
      memory: 4Gi
  extraEnv: []
  extraEnvFrom: []

agent:
  enabled: true
  replicaCount: 1
  # Only used when enabled=false. Must be a base URL reachable by backend.
  externalURL: ""
  # Empty uses the backend Pod IP through the downward API.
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

# Applied to web, backend, agent, migration, and the backend wait container.
nodeSelector: {}
tolerations: []
affinity: {}

ingress:
  enabled: false
  className: "nginx"
  annotations: {}
  hosts: []
  tls: []
```

Each image's empty `tag` falls back to `.Chart.AppVersion`. Scheduling uses only the global `nodeSelector`, `tolerations`, and `affinity` values above; v1 does not duplicate those settings per component.

`backend.extraEnv` and `backend.extraEnvFrom` are appended after managed environment entries so operators can supply OIDC, object storage, proxy, and other advanced settings. Other managed environment variables may be overridden through `backend.extraEnv`, but entries named `DATABASE_URL` or `CANVAS_DATABASE_DRIVER` are rejected: migration, database waiting, `migrate-schema verify`, and the main backend must all target the same database. `backend.extraEnv` must be a list; the forbidden-name scan inspects only map entries with string `name` values, so malformed entries cannot cause a template panic. `web.extraEnv` and `agent.extraEnv` cover their smaller configuration surfaces. There is no separate OIDC values block.

## 4. Resource design

### 4.1 Names and labels

Use the standard `name`, `fullname`, `chart`, `labels`, and `selectorLabels` helpers. Component labels are added to selectors. The rendered parent fullname must not exceed 40 characters, leaving room for derived Service names and the 10-character hash in `<fullname>-migrate-<hash>` within Kubernetes' 63-character name limit.

The ServiceAccount is created by default, automounts no API token, and can be replaced with `serviceAccount.name`.

### 4.2 ConfigMap and Secret

The ConfigMap contains only non-sensitive values:

- `CANVAS_REGISTRATION_ENABLED`
- `CANVAS_ALLOW_PRIVATE_UPSTREAMS`
- `CANVAS_ALLOWED_PRIVATE_UPSTREAM_HOSTS`
- `CANVAS_MCP_ALLOWED_PRIVATE_HOSTS`
- `CANVAS_CORS_ORIGINS`
- `CANVAS_PUBLIC_BASE_URL` when non-empty
- `ENABLE_PROVIDER_PLUGINS`
- `CANVAS_WHISPER_BASE_URL` when non-empty
- `CANVAS_FFMPEG_PATH` when non-empty
- `CANVAS_WORKER_CONCURRENCY`
- `CANVAS_CHANNEL_CONCURRENCY`
- `CANVAS_SHUTDOWN_TIMEOUT`
- `CANVAS_LOG_LEVEL`
- `CANVAS_LOG_FORMAT`

The Secret contains `DATABASE_URL`, `REDIS_URL`, and `YINGCE_AGENT_TOKEN` when applicable. It is not rendered when `secrets.existingSecret` is set.

For bundled PostgreSQL, the URL has the form:

```text
postgresql://<escaped user>:<escaped password>@<host>:<port>/<escaped database>?sslmode=disable
```

For bundled Redis, the URL has the form:

```text
redis://:<escaped password>@<host>:<port>/0
```

User, password, and database path components are URL-escaped. The helper converts query escaping's `+` representation of spaces to `%20` so credentials containing spaces round-trip correctly. CI includes a reserved-character password render check.

Service ports come from `postgresql.primary.service.ports.postgresql` and `redis.master.service.ports.redis`. External URLs are used verbatim and may include their own TLS and database parameters.

### 4.3 Bundled database host inference

When `secrets.existingSecret` is empty and a bundled subchart is enabled, the parent chart infers the unqualified in-namespace Service host unless the corresponding local `host` is non-empty. The helpers honor `nameOverride` and `fullnameOverride` using the pinned common-chart release-name containment and 63-character fullname truncation behavior. PostgreSQL standalone primary uses that fullname directly. Redis appends `-master` **after** the common fullname has been truncated to 63 characters and does not truncate the resulting Service name again. The usual defaults remain `<release>-postgresql` and `<release>-redis-master`.

If `postgresql.namespaceOverride` is non-empty and differs from `.Release.Namespace`, an empty inferred `postgresql.host` fails with directions either to unset/align the override or to set an explicit cross-namespace FQDN. The same rule applies to `redis.namespaceOverride` and `redis.host`. An override equal to the release namespace is allowed. The chart deliberately does not generate cross-namespace FQDNs.

The actual derived PostgreSQL primary Service name and Redis `<fullname>-master` name must be lowercase RFC 1123 labels of at most 63 characters. This rejects dots, underscores, uppercase characters, and overlong results from local overrides or long release names, including a Redis fullname that leaves insufficient room for `-master`. These local-name checks run even when `postgresql.host` or `redis.host` is set explicitly: the host value is only an endpoint-inference escape hatch and does not make an invalid subchart resource acceptable. The global `postgresql.fullnameOverride` remains unsupported for generated URLs as described below.

### 4.4 Persistent data

`persistence.data.enabled=true` creates `<fullname>-data` unless `existingClaim` is set. The default access mode is `ReadWriteOnce`. If `enabled=false`, the backend uses an `emptyDir` mounted at `/data`; this is explicitly ephemeral and is suitable only for testing.

The backend Pod uses `Recreate`, `progressDeadlineSeconds: 3600`, `terminationGracePeriodSeconds: 660`, and `CANVAS_SHUTDOWN_TIMEOUT=10m` by default. Both init containers receive `backend.resources` so resource-quoted namespaces admit them; Kubernetes computes Pod requests using the maximum init-container request rather than summing them with the main container. Its pod security context sets `runAsNonRoot: true`, `runAsUser: 1000`, `runAsGroup: 1000`, `fsGroup: 1000`, and `seccompProfile.type: RuntimeDefault`; each container sets `allowPrivilegeEscalation: false` and drops all Linux capabilities. Explicit UID/GID 1000 avoids depending on the distro-assigned UID of the image's `app` user and makes a freshly mounted `/data` volume writable. `readOnlyRootFilesystem` is not enabled for backend in v1 because upstream does not document all of its write paths.

### 4.5 Web Deployment and Service

The web container listens on port 3000 and uses the upstream image and entrypoint. It has a regular ClusterIP Service named `<fullname>-web`; its type may be `ClusterIP`, `NodePort`, or `LoadBalancer`. An optional explicit `nodePort` is supported for NodePort. The web Pod sets `automountServiceAccountToken: false`, matching backend, agent, and migration Pods. When `web` or `web.service` is not a map, the corresponding web manifests are omitted while aggregated validation reports `web must be a map` or `web.service must be a map`; NOTES uses the same guarded Service-type lookup.

Two startup adaptations are required:

1. Replace every literal `http://backend:8080` upstream occurrence in `/etc/nginx/conf.d/default.conf` with `http://<fullname>-backend:8080` before Nginx starts. This preserves all upstream proxy, WebSocket, SSE, caching, and SPA behavior without copying the entire Nginx configuration into the chart.
2. Remove only the stale `${CANVAS_WEB_HTML_DIR:-/usr/share/nginx/html}/.canvas-publish-lock` directory at container start. Each web Pod has a private container filesystem and no shared web volume, so no other publisher can hold that lock concurrently. Then execute `/usr/local/bin/canvas-web-entrypoint`.

The command uses `/bin/sh`, which is present in the Nginx Alpine image. Backend Service hostnames are DNS labels and are inserted by Helm, not accepted as shell input.

Readiness, liveness, and startup probes use HTTP `GET /` on port 3000. This also keeps web out of ready endpoints until the backend can serve the proxied homepage. Startup uses period 5 seconds and failure threshold 30; readiness and liveness use period 10 seconds and failure threshold 3.

### 4.6 Backend Deployment and Service

The backend listens on 8080 and has a ClusterIP Service named `<fullname>-backend`. The Service is used by Nginx and does not expose the agent bridge's ephemeral port.

Managed environment includes:

- `CANVAS_DATABASE_DRIVER=postgres`
- `CANVAS_AUTO_MIGRATE=false`
- `CANVAS_BACKEND_DATA_DIR=/data`
- `CANVAS_BACKEND_ADDR=:8080`
- `CANVAS_WEB_INDEX_PATH=/srv/web/index.html`
- `GIN_MODE=release`
- `YINGCE_AGENT_URL` when an in-cluster or external agent is configured
- `YINGCE_AGENT_BRIDGE_HOST` when an agent is configured

A `POD_IP` environment variable is populated with `status.podIP`. When `agent.bridgeHost` is empty and an agent is configured, `YINGCE_AGENT_BRIDGE_HOST` uses Kubernetes environment expansion as `$(POD_IP)`. The backend starts its bridge on an ephemeral port on all interfaces; the agent reaches that port directly on the Pod IP. A Service ClusterIP would not work because the bridge port is not fixed or declared.

The `publish-web-assets` init container uses the backend Pod's shared `emptyDir` mounted at `/srv/web`. It runs:

```sh
cp -R /opt/canvas-release/. /srv/web/
```

using the web image with its entrypoint overridden. The backend mounts the same volume read-only.

The `wait-for-migration` init container uses the backend image, receives only database configuration, and repeatedly runs `migrate-schema verify` until it succeeds, sleeping five seconds between attempts. It has no `/data` PVC mount. The main backend container starts only after verification succeeds.

Probes use:

- startup: `/api/health/startup`, period 5 seconds, failure threshold 60;
- liveness: `/api/health/live`, period 10 seconds, failure threshold 3;
- readiness: `/api/health/ready`, period 10 seconds, failure threshold 3.

All use port 8080. A ConfigMap checksum and Secret checksum roll the Deployment when configuration changes.

### 4.7 Agent Deployment and Service

The agent listens on 8081 and has a ClusterIP Service named `<fullname>-agent`. It uses `Recreate` and exactly one replica. The token is passed by `secretKeyRef` to both agent and backend rather than exposing all database secrets to the agent.

The upstream setting is `MAX_CONCURRENT_SESSIONS`, not `YINGCE_AGENT_MAX_SESSIONS`. Render it and the other queue/session settings from the values above. `NODE_MAX_OLD_SPACE_SIZE` receives `agent.nodeMemoryMB`.

The agent has:

- `readOnlyRootFilesystem: true`
- `allowPrivilegeEscalation: false`
- all capabilities dropped
- a memory-backed `emptyDir` mounted at `/tmp`, with `sizeLimit` from `agent.tmpfs.sizeLimit`

Kubernetes `emptyDir` cannot express the Compose tmpfs `noexec` or `nosuid` mount options. The design therefore claims only a memory-backed, size-limited `/tmp`; it does not claim those mount flags. No Docker socket or hostPath is mounted.

Startup uses `GET /healthz` with period 5 seconds and failure threshold 30; readiness and liveness use the same path with period 10 seconds and failure threshold 3 on port 8081.

The Agent Pod has literal `terminationGracePeriodSeconds: 90`. This covers the upstream maximum 60-second kill grace plus cleanup. It also covers an `agent.extraEnv` override of the kill grace because the upstream runtime clamps that setting to 60 seconds; no separate values key is needed.

The backend and in-cluster Agent Pods hash the chart-managed Secret. When an Agent is configured, the token is rendered in that Secret, so changing a direct `secrets.agentToken` rolls the backend and, when enabled, the in-cluster Agent. With an external Agent (`agent.enabled=false` and non-empty `agent.externalURL`), the backend rolls but the externally hosted Agent must be restarted separately. In embedded mode (`agent.enabled=false` and `agent.externalURL=""`), no token is rendered; changing an unused direct token leaves the Secret checksum unchanged and does not roll workloads. The checksum cannot detect changes to an `existingSecret`. After rotating a token used by an Agent, restart the backend and in-cluster Agent together when present (and any externally hosted Agent separately); running Pods keep the old token until restart.

If `agent.enabled=false` and `agent.externalURL` is empty, the chart omits both `YINGCE_AGENT_URL` and `YINGCE_AGENT_BRIDGE_HOST`; the backend uses its embedded runtime. If `externalURL` is set, the chart configures that URL and still requires a token. An external agent must be able to reach the backend Pod IP and ephemeral bridge port; `agent.bridgeHost` can override the advertised host when the cluster network requires a different address.

### 4.8 Migration Job

The Job is named `<fullname>-migrate-<10 lowercase hex characters>`. The hash is derived with SHA-256 from a YAML seed containing the release revision, chart version, backend image, image pull policy, `migrate` values, ServiceAccount name, image pull Secrets, scheduling values, and the `DATABASE_URL` Secret reference. Only the `secretKeyRef` is hashed, never the raw URL or password. Repeated renders are stable, while changing the backend image or migration settings changes the name and avoids updating a Job's immutable Pod template. With the fullname capped at 40 characters, the Job name is at most 59 characters.

A `wait-for-database` init container runs before the main migration container. It uses the same backend image and pull policy, runs `/bin/sh -ec`, and repeatedly executes `migrate-schema status` until PostgreSQL is reachable, sleeping five seconds between attempts. The main container then runs:

```yaml
command: ["migrate-schema"]
args: ["up"]
```

Both containers receive only `CANVAS_DATABASE_DRIVER=postgres` and `DATABASE_URL`, plus the migration resource and container-security settings; the Pod also receives scheduling and Pod-security settings. `activeDeadlineSeconds` bounds both database waiting and migration, while `backoffLimit` bounds migration retries. Waiting for an unavailable database therefore does not consume `up` attempts. The Job does not mount `/data`.

There is no Helm hook-delete policy and no default TTL. With null TTL, Kubernetes does not clean up the current finished Job: it remains inspectable after completion or failure unless deleted or TTL-cleaned. A later ordinary Helm upgrade can delete an old hash-named Job that is absent from the new manifest, and uninstall deletes release resources, so retention across upgrades is not guaranteed. Export Job logs before a later upgrade if long-term retention is needed. Setting `ttlSecondsAfterFinished` enables Kubernetes TTL cleanup when explicitly desired.

### 4.9 Ingress and NOTES

Ingress follows the LangBot shape: `hosts` is a list of hostname strings, each receiving `/` with `Prefix` path type and pointing at the web Service port 3000. `className`, `annotations`, and `tls` pass through values. An empty, null, or omitted className omits `ingressClassName`; null or omitted annotations/TLS omits those blocks.

`NOTES.txt` prints release-specific Service instructions and the production checklist for setting `config.publicBaseURL` and CORS, limiting registration, backing up `/data`, and reviewing host allowlists. With Ingress enabled, a non-empty `config.publicBaseURL` is printed as the configured application origin. If it is empty, NOTES prints the bare Ingress host(s) and tells the operator to use the public scheme configured on the Ingress controller or external load balancer. It does not infer HTTP/HTTPS from `ingress.tls`, so partial TLS, wildcard hosts, and external TLS termination do not produce misleading URLs. It also warns that TTL-cleaned migration Jobs may disappear and must be inspected or exported promptly.

The install notes themselves contain no configured credentials. A full `helm install --dry-run=client` render still intentionally includes all manifests, including chart-managed Secret `stringData`; credential absence must therefore be checked against only release `.info.notes` (or the extracted NOTES section), never against the full dry-run output. Secret placement remains a Task 9 verification concern.

## 5. Render-time validation

Validation aggregates all detected problems and fails rendering with actionable messages. It must use type guards before ranging or indexing user-supplied maps and lists so malformed values produce validation errors rather than template panics.

Rules:

1. `fullname` matches `^[a-z0-9]([-a-z0-9]*[a-z0-9])?$` and is at most 40 characters. `oac.name` and `.Release.Name` are independently validated as Kubernetes label values (at most 63 characters, alphanumeric or `-`, `_`, `.`, beginning and ending with alphanumeric).
2. Parent objects such as `backend`, `web`, `web.service`, `agent`, `agent.tmpfs`, `ingress`, `config`, `secrets`, `postgresql`, `postgresql.auth`, `redis`, `redis.auth`, `persistence`, `persistence.data`, and `migrate` must be maps when present and relevant. Non-map values produce an aggregated type error and nested checks are skipped safely. In particular, `agent=null` fails with `agent must be a map`, `web=null` with `web must be a map`, and `web.service=null` with `web.service must be a map`, rather than causing nil-pointer panics during full rendering or NOTES rendering.
3. `backend.replicaCount` is exactly 1. `backend.extraEnv` must be a list. Entries that are maps with a string `name` equal to `DATABASE_URL` or `CANVAS_DATABASE_DRIVER` are rejected with directions to use `secrets.*` or bundled `postgresql.*` values; malformed entries are skipped by this name scan and cannot panic.
4. `web.replicaCount` is a positive integer.
5. `agent.enabled` must be a boolean; `--set-string agent.enabled=false` and other non-boolean values fail rather than being treated as truthy strings. When `agent.enabled=true`:
   - `agent.replicaCount` is exactly 1;
   - `maxSessions` and `sessionCap` are integers from 1 through 64;
   - `nodeMemoryMB` is an integer from 1 through 8192;
   - `maxQueue` is an integer from 1 through 1024;
   - `queueTimeoutSeconds` is an integer from 1 through 600;
   - `bodyTimeoutSeconds` is an integer from 1 through 300;
   - `killGraceSeconds` is an integer from 1 through 60;
   - `orphanTTLSeconds` is an integer from 1 through 604800;
   - `agent.tmpfs` is a map and `agent.tmpfs.sizeLimit` is a non-empty Kubernetes-style quantity matching `^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)([eE][+-]?[0-9]+|Ki|Mi|Gi|Ti|Pi|Ei|[numkKMGTPE])?$`, including normal integer, decimal, exponent, SI, and binary forms; `not-a-quantity` is rejected;
   - `agent.extraEnv` is a list.

   Each invalid runtime value produces a field-specific message. These eight runtime ranges and the tmpfs/extraEnv types are not validated when `agent.enabled=false` because the in-cluster Agent and its settings are unused; `agent.enabled` itself and `externalURL` remain subject to validation.
6. `web.service.type` is one of `ClusterIP`, `NodePort`, or `LoadBalancer`. A non-null `web.service.nodePort` is an integer from 30000 through 32767. Null is accepted and lets Kubernetes allocate the port.
7. `ingress` must be a map and `ingress.enabled` must be a boolean; `--set-string ingress.enabled=false` and other non-boolean values fail rather than being treated as truthy strings. When `ingress.enabled=true`:
   - `className` must be a string when non-null; an empty, null, or omitted value omits `ingressClassName`.
   - Null or omitted `annotations` means omission. Otherwise `annotations` must be a map and every key and value must be a string; numeric, boolean, map, list, and null annotation values fail with the offending key.
   - Null or omitted `tls` means omission. Otherwise `tls` must be a list (an empty list is allowed), and every entry must be a map. Within each entry, an omitted `secretName` or `hosts` is accepted, but an explicitly null or wrong-typed `secretName`/`hosts` fails cleanly. `secretName` must be a string when present (empty string allowed), and `hosts` must be a list when present (empty list allowed). Scalar and list TLS entries are rejected.
   - `hosts` must be a non-empty list for the Ingress itself; null, a non-list, an empty list, or an invalid entry fails cleanly. TLS host entries use the same syntax but may be an empty list.
   - Every Ingress/TLS host must be a non-empty string of at most 253 characters matching `^(\*\.)?[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?(\.[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?)*$`. Thus labels are lowercase DNS labels of at most 63 characters with no leading/trailing hyphen, a single ordinary label is valid, and at most one leading `*.` wildcard label is accepted. Schemes, ports, paths, whitespace, uppercase, underscores, bare `*`, and additional wildcard labels are rejected.

   These className/annotations/tls/hosts checks are skipped when ingress is disabled because those settings are unused; the ingress map and enabled boolean remain validated.
8. `persistence.data.accessMode` is non-empty. `ReadOnlyMany` is rejected only when this chart creates the data PVC (`enabled=true` and no `existingClaim`); it is irrelevant for ephemeral storage or an existing claim.
9. When `secrets.existingSecret` is empty:
   - bundled PostgreSQL requires non-empty string `postgresql.auth.username`, `postgresql.auth.database`, and `postgresql.auth.password`;
   - external PostgreSQL requires a non-empty `secrets.databaseUrl` beginning with `postgres://` or `postgresql://` and containing a host;
   - bundled Redis requires a non-empty `redis.auth.password`;
   - external Redis requires a non-empty `secrets.redisUrl` beginning with `redis://` or `rediss://` and containing a host;
   - an in-cluster or external agent requires `secrets.agentToken` of at least 32 printable, non-whitespace ASCII characters matching `^[!-~]+$`. Non-ASCII text and leading, trailing, or internal whitespace are rejected because the backend trims the token before sending it while the Node Agent compares the raw string and uses JavaScript `.length` (UTF-16 code units). ASCII makes byte length and JavaScript length identical and prevents invisible whitespace mismatches. The short-token error retains the `secrets.agentToken must contain at least 32 characters` prefix; malformed character content has a separate actionable error.
10. `REPLACE_ME` and `CHANGE-ME` placeholders in directly supplied credentials and agent tokens are rejected.
11. Setting both `secrets.existingSecret` and any direct `secrets.databaseUrl`, `secrets.redisUrl`, or `secrets.agentToken` is rejected as ambiguous.
12. `secrets.databaseUrl` is rejected while `postgresql.enabled=true`, and `secrets.redisUrl` is rejected while `redis.enabled=true`; those modes use their subchart auth values.
13. `agent.externalURL` must be empty when `agent.enabled=true`. When it is non-empty with `agent.enabled=false`, it must be an absolute `http` or `https` URL with a host.
14. `secrets.existingSecret` must be a string; non-string values fail validation and cannot suppress direct-secret checks. When non-empty it must also be a valid Kubernetes Secret name under the DNS-subdomain rules: lowercase RFC 1123 labels separated by dots, at most 253 characters total, each label at most 63 characters and beginning/ending with a lowercase alphanumeric character, with only lowercase alphanumeric characters and hyphens within labels. Dotted names such as `canvas.runtime.database` and a valid 253-character name are accepted; uppercase, underscores, leading/trailing/double dots, overlong labels, and names over 253 characters are rejected. Wildcards are not accepted.
15. While the chart generates bundled database URLs (`secrets.existingSecret` empty), configurations whose actual subchart credentials or endpoints cannot be inferred are rejected with directions to supply a complete external URL instead: PostgreSQL/Redis `auth.existingSecret`, global PostgreSQL auth username/database/password/existingSecret/name/port overrides, global Redis password, Redis `auth.enabled=false`, PostgreSQL/Redis TLS, PostgreSQL replication, and Redis replication or Sentinel. Local subchart `nameOverride`/`fullnameOverride` and the explicit `host` overrides remain supported subject to endpoint/name validation. A non-empty `postgresql.namespaceOverride` or `redis.namespaceOverride` that differs from `.Release.Namespace` requires a non-empty corresponding explicit `host`; equal namespace overrides are allowed. The derived PostgreSQL primary Service name and Redis final `<fullname>-master` Service name must be valid lowercase RFC 1123 labels of at most 63 characters, even when an explicit host is set. Name/host/namespaceOverride values must be strings or null. The Redis check deliberately includes the unsuffixed-then-appended `-master` behavior of the pinned common chart.
16. `migrate.backoffLimit` must be an integer greater than or equal to 0; `migrate.activeDeadlineSeconds` must be an integer greater than 0; and `migrate.ttlSecondsAfterFinished` must be null or an integer greater than or equal to 0.

When `secrets.existingSecret` is set, the parent chart does not inspect or validate that Secret's contents because its templates do not `lookup` the external Secret. This does not disable lookup behavior in the Bitnami dependencies: if either bundled PostgreSQL/Redis subchart remains enabled, its own password-management helpers may use `lookup` and require Secret-read permission. The external Secret owner is responsible for the required keys; in particular, `YINGCE_AGENT_TOKEN` must contain exactly the shared token with no surrounding whitespace or trailing newline. The operator must separately configure the bundled PostgreSQL/Redis subchart credentials to match that URL. In this mode the parent chart does not require `postgresql.auth.password` or `redis.auth.password` for URL construction; the subchart's own values determine its authentication. Rotating the external Secret does not trigger a Helm rollout: after rotating a token used by an Agent, restart the backend and in-cluster Agent together when present, and any externally hosted Agent separately, because running Pods retain the old token until restart. The Secret checksum annotation covers only the chart-managed Secret, not `existingSecret` contents.

## 6. Dependencies

`Chart.yaml` declares:

```yaml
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

PostgreSQL `16.7.27` carries appVersion `17.6.0`; Redis `20.13.4` carries appVersion `7.4.3`. `Chart.lock` is generated with `helm dependency update` and committed. Downloaded dependency archives under `charts/open-ai-canvas/charts/` remain ignored.

The pinned subcharts expose image repository and tag values. They remain overridable for private registries or corrected Bitnami tags. This work environment has no Kubernetes cluster and could not verify Docker Hub image availability; CI validates chart rendering and resource schemas, not image pulls or runtime behavior.

## 7. Documentation and verification

`README.md` includes:

- prerequisites and Kubernetes version;
- required credentials and a quick-start values file using generated secrets, including the direct-token ASCII/whitespace rule and the exact-token requirement for an external Secret;
- bundled versus external PostgreSQL/Redis configuration and required Secret keys;
- in-cluster, disabled, and external agent behavior, including the external bridge-network requirement and the need to restart backend and Agent together after rotating an `existingSecret` token;
- public URL/CORS and OIDC-through-`extraEnv` examples;
- Ingress examples for large uploads, WebSockets, SSE buffering/timeouts, and TLS;
- persistence, `fsGroup`, backup of `/data`, and the single-backend limitation;
- migration and upgrade behavior, including Job readiness, naming, inspection, and retention;
- image/dependency mirror overrides and the verified scope of testing.

`ci/test-values.yaml` enables the bundled databases, agent, persistence, Ingress, and an explicit NodePort. It contains only dummy CI credentials and a 64-character dummy agent token.

Verification commands and expected results:

1. `helm dependency update charts/open-ai-canvas` succeeds.
2. `helm lint charts/open-ai-canvas` succeeds with CI values.
3. `helm template --kube-version 1.32.0 open-ai-canvas-ci charts/open-ai-canvas -f charts/open-ai-canvas/ci/test-values.yaml` renders successfully.
4. The same rendered stream passes `kubeconform -kubernetes-version 1.32.0 -ignore-missing-schemas -summary` with zero invalid resources.
5. Rendering with both subcharts disabled and a dotted or valid 253-character `secrets.existingSecret` succeeds; rendering with `agent.enabled=false` and an external URL also succeeds. Invalid Secret-name probes for uppercase, underscores, leading/trailing/double dots, an overlong label, and a name over 253 characters fail with the DNS-subdomain message.
6. Negative probes fail with the intended message for a missing, short, whitespace-containing, or non-ASCII agent token; every out-of-range/non-integer Agent runtime knob; invalid Agent boolean, tmpfs, quantity, and extraEnv types; `agent=null`, `web=null`, and `web.service=null`; missing external database URL; two backend replicas; non-list `backend.extraEnv`; `DATABASE_URL`/`CANVAS_DATABASE_DRIVER` entries in `backend.extraEnv`; invalid nodePort; null Ingress hosts; and placeholder credentials. Malformed `backend.extraEnv` entries do not panic the forbidden-name scan. Valid minimum and maximum runtime boundaries render, while disabled Agent mode does not validate unused runtime settings.
7. A reserved-character database password renders a parseable percent-encoded `DATABASE_URL`.
8. Secret inspection confirms that `DATABASE_URL`, `REDIS_URL`, and `YINGCE_AGENT_TOKEN` appear only in Secret resources or secretKeyRef entries, never in the ConfigMap.
9. `python scripts/generate_index_html.py` is run; any landing-page change is committed, and `python scripts/generate_index_html.py --check` passes.
10. Database naming probes confirm successful renders for `namespaceOverride` equal to the release namespace and for cross-namespace overrides with explicit hosts. Cross-namespace overrides without hosts fail actionably. Dotted/invalid PostgreSQL and Redis `nameOverride`/`fullnameOverride` values fail even with explicit hosts, and long Redis/fullname/release combinations whose final `-master` Service exceeds 63 characters fail rather than being silently truncated. Default and short-override URLs remain `<release>-postgresql` and `<release>-redis-master`; a 56-character Redis fullname produces a valid 63-character `<fullname>-master` URL host. The default CI render retains 29 resources and the existing resource names, with `automountServiceAccountToken: false` on the web Deployment.

No live-cluster install, database migration, container pull, or browser end-to-end test is claimed.

## 8. Non-goals

The following are intentionally outside v1:

- SQLite deployments and migration from SQLite to PostgreSQL;
- host updater installation or updater-socket mounting;
- horizontal backend scaling or shared local-media storage coordination;
- backup CronJobs, restore automation, and PostgreSQL/Redis cluster topologies;
- NetworkPolicies, ServiceMonitor, PodDisruptionBudgets, and HPA;
- dedicated OIDC, OSS, COS, or payment-plugin values blocks;
- object-storage-specific IAM templates;
- copying or vendoring the full upstream Nginx configuration;
- support for multiple backend replicas behind one ephemeral agent bridge.

Advanced upstream settings remain available through `extraEnv` and `extraEnvFrom` without expanding the chart's bespoke values contract.
