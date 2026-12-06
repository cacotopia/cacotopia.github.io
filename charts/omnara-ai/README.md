# Omnara

[Omnara](https://www.omnara.com) is an open-source managed agent platform — a
self-hostable alternative to managed agent APIs. This chart deploys its
control plane (API, worker, web UI and maintenance loop) on Kubernetes, using
the `ghcr.io/omnara-ai/omnara-*` container images.

## TL;DR

```console
helm repo add cacotopia https://cacotopia.github.io/charts/
helm repo update

# 1. create a values file with the required secrets (see below)
helm install omnara cacotopia/omnara -f my-values.yaml
```

Rendering fails fast with an explicit error list until every required value is
provided, or `secrets.existingSecret` points at an externally managed Secret.

## Architecture

| Component | Kind | Purpose |
|-----------|------|---------|
| `api` | Deployment (default 2 replicas) | HTTP API, serves `/api`, `/mcp`, `/healthz` on port 8080, metrics on 8081 |
| `web` | Deployment (default 2 replicas) | Web UI on port 8080 |
| `worker` | Deployment (default 2 replicas) | Async task execution, graceful drain on SIGTERM, metrics on 8082 |
| `maintenance` | Deployment (1 replica) | Periodic maintenance loop, metrics on 8083 |
| `migrate` | pre-install/pre-upgrade hook Job | Database migrations (hook weight -20) |
| `bucket-init` | optional hook Job | Creates S3-compatible buckets (hook weight -30) |

All control-plane processes share one `ReadWriteMany` PVC (the "memory"
volume) and read configuration from one ConfigMap plus one Secret.

## Prerequisites

- Kubernetes **>= 1.27** (enforced via `kubeVersion`)
- A StorageClass supporting `ReadWriteMany` with advisory locks, atomic
  rename, case-sensitive paths and fsync (NFS / CephFS / EFS and similar)
- PostgreSQL and a Redis-compatible server (e.g. Valkey), reachable from the
  cluster network
- An S3-compatible bucket (AWS S3, MinIO, RustFS, …)

## Required values

When letting the chart manage the Secret (`secrets.existingSecret` empty):

```yaml
publicUrl: "https://omnara.example.com"

secrets:
  databaseUrl: "postgres://omnara:******@postgres:5432/omnara?sslmode=require"
  redisUrl: "redis://valkey:6379/0"
  # openssl rand -base64 32, wrapped as {"v1":"<base64>"}
  secretEncryptionKeys: '{"v1":"<base64-32-byte>"}'
  secretEncryptionActiveKeyId: "v1"
  # openssl rand -base64 32; identical on api and worker
  skillDownloadSigningKey: "<base64-32-byte>"
  blobS3:
    bucket: "omnara"
    region: "us-east-1"
    # empty endpoint => AWS default credential chain (e.g. IRSA);
    # MinIO/RustFS require endpoint AND access keys
    endpoint: "http://minio:9000"
    accessKeyId: "******"
    secretAccessKey: "******"
```

Alternatively set `secrets.existingSecret` to a Secret created by External
Secrets or similar; it must contain every `OMNARA_*` key that
`templates/secret.yaml` would have created. In this mode all built-in secret
validation is skipped.

Render-time validation rejects placeholders (`REPLACE_ME`/`CHANGE-ME`),
non-base64 key material, malformed `secretEncryptionKeys` (JSON string or
YAML map), and an active key id absent from the key map. The three components
mounting the memory PVC (api/worker/maintenance) automatically receive
`OMNARA_MEMORY_DIR` pointing at `memory.mountPath`.

## Ingress

The Ingress replaces the compose gateway container. API prefixes
(`/api`, `/mcp`, `/install`, `/.well-known`, `/healthz`) route to the API
service, everything else to the web service. Point DNS at
`ingress.hosts` and provide TLS certificates; the API validates the Host
header, so the nginx `upstream-vhost` annotation is added automatically when
`ingress.forceHostHeader` is enabled. When `ingress.hosts` is empty, the host
is derived from `publicUrl`; if neither provides a host, rendering fails fast
instead of producing an Ingress without rules.

## Hardening features

All are opt-in and covered by the chart's CI test values:

- **HPA** (`autoscaling.enabled`): CPU-based scaling for api and worker.
  Requires `api.resources.requests.cpu` and `worker.resources.requests.cpu`;
  rendering fails otherwise, because utilization cannot be computed without
  requests.
- **PodDisruptionBudget** (`podDisruptionBudget.enabled`): one PDB each for
  api/worker/web (`minAvailable` or `maxUnavailable`). The single-replica
  maintenance component is intentionally excluded.
- **NetworkPolicy** (`networkPolicy.enabled`): ingress from the ingress
  controller namespace plus same-release pods; optional egress allowlist
  (DNS + same-release pods + `allowedEgressCidrs`). External databases,
  caches and blob stores outside the release namespace must be added there.
- **ServiceMonitor** (`serviceMonitor.enabled`): selects only the three
  Services exposing a `metrics` port; the web Service is never targeted.
- Pods run non-root with the RuntimeDefault seccomp profile. The worker
  additionally requires `SYS_CHROOT` + privilege escalation for script
  editing — see the comment in `values.yaml`.

## Common operations

```console
# render with the chart's CI-style values (all optional features enabled)
helm template omnara cacotopia/omnara -f ci/test-values.yaml

# let the chart create buckets instead of pre-creating them
# (requires secrets.blobS3.endpoint)
helm upgrade omnara cacotopia/omnara --set bucketInit.enabled=true

# use an externally managed Secret
helm upgrade omnara cacotopia/omnara \
  --set secrets.existingSecret=omnara-external-secrets
```

## Values

A full list with inline comments lives in [`values.yaml`](values.yaml). The
most commonly customized sections are `secrets`, `memory` (shared RWX
volume), `ingress`, per-component `resources`/`replicaCount`, and the
`autoscaling` / `podDisruptionBudget` / `networkPolicy` / `serviceMonitor`
feature flags.
