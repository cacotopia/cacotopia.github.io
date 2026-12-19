# LoomAgent Helm Chart

Deploys LoomAgent `1.1.3` on Kubernetes using the same services and defaults as
the upstream Docker Compose deployment:

| Component | Default | Purpose |
| --- | --- | --- |
| Frontend | User-built Nginx image | Vue SPA and `/prod-api/` reverse proxy |
| Backend | User-built JDK 21 image | LoomAgent server on port 8080 |
| MySQL | `mysql:8.0` | Primary database `ry-vue` |
| Redis | `redis:6.2` | Cache and session infrastructure |
| MinIO | upstream pinned release | S3-compatible personal cloud workspace storage |
| Qdrant | `qdrant/qdrant:v1.18.1` | Default knowledge-base vector store, REST port 6333 |

MySQL, Redis, MinIO and Qdrant can be disabled individually and replaced with
external services. The chart does **not** deploy the optional Milvus/etcd
profile, SnailJob, `ry-job`, or the upstream demonstration-data scripts.

The backend is intentionally limited to one replica: knowledge files and logs
use RWO volumes, and the optional Docker sandbox is node-local.

## Prerequisites

- Kubernetes `>=1.27-0`; the rendered manifests are checked against Kubernetes
  1.32 in this repository's CI.
- Helm 3.x.
- A default StorageClass, or pre-created PersistentVolumeClaims / explicit
  storage classes for the stateful components.
- Enough capacity for MySQL, Redis, MinIO, Qdrant, backend knowledge files and
  logs. The default PVC requests total 70 GiB: 20 + 5 + 20 + 10 + 10 + 5.
  Allow additional space for backups, logs growth and filesystem overhead.
- Backend and frontend images built from the upstream `1.1.3` source tag.

The upstream project does not publish pullable backend/frontend images.
`images.backend.repository` and `images.frontend.repository` are therefore
required. An empty image tag falls back to `Chart.yaml`'s `appVersion`, currently
`1.1.3`.

## Build the application images

From a checkout of the official repository at tag `1.1.3`:

```bash
git clone --branch 1.1.3 --depth 1 https://gitee.com/mtour/loom-agent.git
cd loom-agent

docker build \
  -f deploy/docker/backend/Dockerfile \
  -t registry.example.com/loom-agent-backend:1.1.3 \
  backend

docker build \
  -f deploy/docker/frontend/Dockerfile \
  --build-context deploy=deploy/docker/frontend \
  --build-arg VITE_APP_DEMO_LOGIN=false \
  -t registry.example.com/loom-agent-frontend:1.1.3 \
  frontend

docker push registry.example.com/loom-agent-backend:1.1.3
docker push registry.example.com/loom-agent-frontend:1.1.3
```

Adapt the registry, platform and tags to your environment. If the frontend
build needs the demonstration-login button, set
`VITE_APP_DEMO_LOGIN=true` at **build time**. Setting
`backend.demoEnabled=true` only enables the backend's demonstration-mode
restrictions; it does not change the already-built frontend.

## Quick start

Create a values file with your image references and strong, unique passwords:

```yaml
images:
  backend:
    repository: registry.example.com/loom-agent-backend
    tag: "1.1.3"
  frontend:
    repository: registry.example.com/loom-agent-frontend
    tag: "1.1.3"

secrets:
  mysqlPassword: "<long-random-mysql-password>"
  redisPassword: "<long-random-redis-password>"
  minioRootUser: "<minio-access-key-at-least-3-characters>"
  minioRootPassword: "<minio-secret-key-at-least-8-characters>"
  qdrantApiKey: "" # optional; set a strong key for production

ingress:
  enabled: true
  className: nginx
  hosts:
    - loom.example.com
  tls:
    - secretName: loom-example-com-tls
      hosts:
        - loom.example.com
```

Install from this repository checkout:

```bash
kubectl create namespace loomagent
helm install loomagent ./charts/loomagent \
  --namespace loomagent \
  --values my-loomagent-values.yaml
```

Without Ingress, forward the frontend Service:

```bash
kubectl --namespace loomagent port-forward \
  svc/loomagent-frontend 8080:80
```

Then open `http://127.0.0.1:8080`. The initial administrator account is
`admin / admin123`. Change it immediately after the first login.

The Service name includes the Helm release fullname. Use
`kubectl get svc -n loomagent` if you chose a different release name.

## Use an existing Secret

Set `secrets.existingSecret` to disable creation of the chart-managed Secret:

```yaml
secrets:
  existingSecret: loomagent-credentials
```

The Secret must contain these keys unless a key is explicitly optional:

| Key | Required | Used by |
| --- | --- | --- |
| `mysql-password` | yes | MySQL and backend |
| `redis-password` | yes | Redis and backend |
| `minio-root-user` | yes | MinIO and backend S3 client |
| `minio-root-password` | yes | MinIO and backend S3 client |
| `qdrant-api-key` | no, but recommended externally | Qdrant and backend |

Example:

```bash
kubectl --namespace loomagent create secret generic loomagent-credentials \
  --from-literal=mysql-password='<mysql-password>' \
  --from-literal=redis-password='<redis-password>' \
  --from-literal=minio-root-user='<minio-access-key>' \
  --from-literal=minio-root-password='<minio-secret-key>' \
  --from-literal=qdrant-api-key='<qdrant-api-key>'
```

When external MySQL, Redis or MinIO is used, these values must be the
credentials for those external services. Helm does not read or validate the
contents of an existing Secret. Rotating that Secret does not automatically
restart Pods; restart the affected workloads after changing credentials.

## External data services

Each built-in data service is enabled by default. To use an external service,
disable it and provide its address:

```yaml
mysql:
  enabled: false
  host: mysql.example.internal
  port: 3306
  database: ry-vue
  username: loomagent

redis:
  enabled: false
  host: redis.example.internal
  port: 6379

minio:
  enabled: false
  endpoint: https://minio.example.internal
  bucket: loom-agent-cloud
  region: us-east-1
  addressingStyle: path

qdrant:
  enabled: false
  host: qdrant.example.internal
  port: 6333
```

Requirements:

- MySQL 8.0 with `utf8mb4`; the upstream deployment also sets
  `lower_case_table_names=1`. That setting must be chosen when the external
  MySQL data directory is initialized and cannot be changed safely afterward.
- An account with the required privileges on the configured database. The
  bundled MySQL Deployment currently supports only `mysql.username=root`;
  external MySQL can use a non-root account.
- Redis reachable at the configured host and port, with the password stored in
  the Secret.
- An S3 endpoint. The backend can auto-create the configured bucket when its
  credentials have permission to do so; otherwise create it in advance.
- Qdrant's REST endpoint, normally port `6333`. gRPC `6334` is not used.

### Initialize an external MySQL database

The chart's automatic SQL initialization applies only to the **bundled** MySQL
instance on an empty data directory. For an external database, create and select
the database, then import the files in order:

```bash
mysql -h mysql.example.internal -u root -p \
  -e "CREATE DATABASE IF NOT EXISTS \`ry-vue\` \
      CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;"

mysql -h mysql.example.internal -u root -p ry-vue \
  < charts/loomagent/files/mysql/01-schema.sql

mysql -h mysql.example.internal -u root -p ry-vue \
  < charts/loomagent/files/mysql/02-seed.sql
```

`01-schema.sql` contains `DROP TABLE IF EXISTS` statements. Do **not** rerun it
against a database that already contains data. Back up first, and never treat
these files as an upgrade/migration script for an existing installation.

## Persistence and first initialization

Persistence can be configured independently:

```yaml
persistence:
  keep: true
  mysql:
    enabled: true
    existingClaim: ""
    storageClass: fast-ssd
    accessMode: ReadWriteOnce
    size: 20Gi
```

The same pattern applies to `redis`, `minio`, `qdrant`, `backendData` and
`backendLogs`.

- `storageClass: ""` omits `storageClassName` and uses the cluster default.
- `existingClaim` uses a pre-created PVC and skips chart creation.
- `enabled: false` uses `emptyDir`; data is lost when the Pod is rescheduled.
- `persistence.keep: true` adds `helm.sh/resource-policy: keep` to PVCs created
  by the chart, so `helm uninstall` does not deliberately delete them.
- Disabling a built-in data service also prevents creation of its corresponding
  chart-managed PVC. Backend data/log PVCs are unaffected.

For bundled MySQL, the schema and seed files are mounted from a ConfigMap into
`/docker-entrypoint-initdb.d`. They run only when MySQL initializes an empty
data directory. Subsequent Helm upgrades, SQL ConfigMap changes or Pod restarts
do not reimport them. Set `mysql.initialize=false` after the initial import if
you do not need the init files mounted anymore.

Changing `secrets.mysqlPassword` after first initialization does **not** change
the MySQL root password. Change the account password in MySQL and update the
Secret together. If you retain the PVC and recreate the release, use the
database password that matches the existing data directory.

Back up MySQL, MinIO, Qdrant and `/app/data` before upgrades, PVC restoration or
cluster migration.

## Sandbox execution security

Unlike Docker Compose, the chart disables code execution sandboxing by default:

```yaml
backend:
  sandbox:
    enabled: false
```

To use a remote Docker API or a restricted socket proxy:

```yaml
backend:
  sandbox:
    enabled: true
    dockerHost: tcp://docker-socket-proxy.example.internal:2375
    mountDockerSocket: false
```

Alternatively, mount the node's Docker socket:

```yaml
backend:
  sandbox:
    enabled: true
    dockerHost: ""
    mountDockerSocket: true
    dockerSocketPath: /var/run/docker.sock
  nodeSelector:
    loomagent-sandbox-node: "true"
```

`dockerHost` and `mountDockerSocket` are mutually exclusive. Mounting
`/var/run/docker.sock` gives the backend control over that node's Docker daemon,
which is effectively root-equivalent. Use a dedicated, isolated node and a
restricted socket proxy where possible; do not expose an unauthenticated Docker
API to the network.

The upstream executor starts sandbox containers with Docker's `pull=never`
policy. Therefore `backend.sandbox.image`, by default
`python:3.11-slim`, must already be present on the node whose Docker daemon the
backend uses. Pre-pull any custom sandbox image there as well. The chart does
not run a DaemonSet or pre-pull Job for this purpose.

## Ingress, SSE and uploads

The default Nginx configuration forwards `/prod-api/` to the actual Helm-managed
backend Service and sets:

- `client_max_body_size 25m`;
- `proxy_buffering off` and `proxy_cache off`;
- 600-second read/send timeouts;
- SPA fallback to `index.html`.

When `ingress.className` is `nginx` and
`ingress.nginxSSEAnnotations=true`, the chart also adds matching nginx-ingress
annotations for body size, buffering and timeouts. User-supplied
`ingress.annotations` override these defaults. Disable the automatic
annotations when using a different ingress controller.

## Additional configuration

- `backend.datasource.additionalAllowedHosts` extends
  `AGENT_DATASOURCE_ALLOWED_HOSTS`. The chart always includes the actual MySQL
  host, including the release-specific internal Service name. Add only
  hostnames or IPs, without schemes or ports, for other external data sources.
- `backend.extraEnv` appends environment variables to the managed `env` list.
  This can intentionally override a managed value, for example a custom JDBC
  URL. `backend.extraEnvFrom` adds ConfigMap/Secret `envFrom` sources.
- `imagePullSecrets`, global `nodeSelector`, `tolerations` and `affinity` are
  available. The backend can override scheduling with its own `nodeSelector`,
  `tolerations` and `affinity`.
- `backend.javaOpts`, resource requests/limits and timezone are configurable.
- `service.type` supports `ClusterIP`, `NodePort` and `LoadBalancer`; only the
  frontend Service is exposed by these settings.

The upstream seed contains a legacy RuoYi `sys_oss_config` MinIO row pointing at
`127.0.0.1:9000` with example credentials. LoomAgent's personal cloud workspace
uses the chart-rendered `AGENT_CLOUD_*` variables. If you use the legacy RuoYi
OSS-backed features, update that row in the administration UI or database with
the reachable MinIO endpoint and valid credentials; the chart intentionally
does not rewrite seed data.

## Included upstream SQL

The files under `files/mysql` come from LoomAgent `1.1.3` and retain their
upstream licenses:

- `01-schema.sql` — schema only, SHA-256
  `82e314485d370afc51f16f2e8c64526e3205bb177a1ba8cc320e0c596abde81c`
- `02-seed.sql` — menus, dictionaries, clients and other seed data, SHA-256
  `a6d4ad9eafdeaa6da2b5d30e8e48136a216ed95c8865c5af040d5e091e6d0cd9`
- `LICENSE-loom-agent` — LoomAgent MIT license.
- `LICENSE-ruoyi-vue-plus` — upstream RuoYi-Vue-Plus MIT license notice.

They are stored in ConfigMap `binaryData` so their exact bytes are preserved;
Kubernetes decodes them when mounting the ConfigMap volume.

## Sources

- Website: <https://loomagent.net/>
- Official source repository: <https://gitee.com/mtour/loom-agent>
- Deployment reference: `deploy/docker/docker-compose.yml` and
  `deploy/docker/frontend/nginx.conf` in the upstream `1.1.3` tag.
