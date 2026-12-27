# CrewAI

CrewAI is a framework for orchestrating role-playing, autonomous AI agents. By fostering collaborative intelligence, CrewAI empowers agents to work together seamlessly tackling complex tasks.

This chart (maintained in the `cacotopia` Helm repository) deploys the `crewaiinc/crewai` container on Kubernetes with persistence, ingress, autoscaling, health probes and optional ArgoCD Image Updater integration.

## TL;DR

```console
helm repo add cacotopia https://cacotopia.github.io/charts/
helm repo update

# provide at least one LLM credential, then install
helm install crewai cacotopia/crewai \
  --set crewai.openaiApiKey.value=sk-your-api-key
```

## Prerequisites

- Kubernetes **>= 1.23** (enforced via `kubeVersion`; required by the
  `autoscaling/v2` HPA and `networking.k8s.io/v1` Ingress)
- Helm 3
- A default StorageClass when `persistence.enabled=true` (the default), or an
  existing PVC via `persistence.existingClaim`
- An API key for at least one supported LLM provider

## Chart concepts

### Validation gate

The chart renders a validation template that fails fast with the full list of
problems instead of producing a broken deployment:

- `autoscaling.enabled=true` requires `resources.requests.cpu` (an HPA scaled
  on CPU utilization cannot compute utilization without a request).
- `serviceAccount.create=false` requires `serviceAccount.name` to point at an
  existing ServiceAccount, otherwise the Deployment would reference a
  non-existent account.

### Health probes

Probes are enabled by default. With `probes.httpPath` empty the chart uses
**TCP socket probes** against the service port, which work without knowing the
application's HTTP routes. Set `probes.httpPath` (e.g. `/health`) to switch all
three probes (startup/readiness/liveness) to HTTP GET.

### Persistence

| Volume | Mount | Default |
|--------|-------|---------|
| `data` | `/app/data` | enabled, RWO, 512Mi, cluster default StorageClass |
| `backup` | `/app/data/backups` | **disabled**; requires an RWX-capable StorageClass when enabled |

`storageClass` is intentionally empty so the cluster default is used. The
previous defaults hard-coded Ceph classes (`ceph-rbd`/`cephfs`) which made
fresh installs Pending on clusters without Ceph.

## Common tasks

```console
# use an existing Secret for credentials (keys: openai-api-key, crewai-api-key,
# anthropic-api-key, azure-openai-api-key)
helm install crewai cacotopia/crewai \
  --set crewai.openaiApiKey.existingSecret=my-crewai-secrets

# enable an Ingress
helm upgrade crewai cacotopia/crewai --install \
  --set ingress.enabled=true \
  --set ingress.className=nginx \
  --set ingress.hosts[0].host=crewai.example.com

# enable autoscaling (CPU request is mandatory and validated)
helm upgrade crewai cacotopia/crewai --install \
  --set autoscaling.enabled=true \
  --set resources.requests.cpu=250m
```

## Parameters

### Global / image

| Name | Description | Default |
|------|-------------|---------|
| `enabled` | Whether to render the chart resources. | `true` |
| `replicaCount` | Replicas (ignored when autoscaling is enabled). | `1` |
| `image.repository` | Container image repository. | `crewaiinc/crewai` |
| `image.tag` | Image tag (falls back to `appVersion`). | `0.121.1` |
| `image.pullPolicy` | Image pull policy. | `IfNotPresent` |
| `image.autoupdate.enabled` | Render an ArgoCD Image Updater CR. | `false` |
| `imagePullSecrets` | Image pull secrets. | `[]` |
| `deployment.strategy.type` | Deployment update strategy. | `Recreate` |

### Runtime / service account / probes

| Name | Description | Default |
|------|-------------|---------|
| `serviceAccount.create` | Create a ServiceAccount. | `true` |
| `serviceAccount.name` | Existing SA name; required when `create=false`. | `""` |
| `serviceAccount.annotations` | Annotations for the created SA. | `{}` |
| `podAnnotations` | Pod annotations. | `{}` |
| `podSecurityContext` / `securityContext` | Pod / container security context. | `{}` |
| `initContainers` | Extra init containers. | `[]` |
| `probes.enabled` | Render startup/readiness/liveness probes. | `true` |
| `probes.httpPath` | HTTP probe path; empty = TCP socket probes. | `""` |
| `probes.initialDelaySeconds` | Readiness/liveness initial delay. | `5` |
| `probes.periodSeconds` | Probe interval. | `10` |
| `probes.timeoutSeconds` | Probe timeout. | `3` |
| `probes.failureThreshold` | Consecutive failures before unhealthy. | `3` |
| `probes.startupFailureThreshold` | Startup probe failure threshold. | `30` |

### Service / Ingress

| Name | Description | Default |
|------|-------------|---------|
| `service.type` | Service type. | `ClusterIP` |
| `service.port` | Service / container port. | `8000` |
| `service.nodePort` | NodePort when `service.type=NodePort`. | `""` |
| `ingress.enabled` | Create an Ingress. | `false` |
| `ingress.className` | Ingress class name. | `""` |
| `ingress.annotations` | Ingress annotations. | `{}` |
| `ingress.hosts` | Host/path rules. | `crewai.local` → `/` |
| `ingress.tls` | TLS configuration. | `[]` |

### Scaling / scheduling

| Name | Description | Default |
|------|-------------|---------|
| `resources` | Container resource requests/limits. | `{}` |
| `autoscaling.enabled` | Create an `autoscaling/v2` HPA. | `false` |
| `autoscaling.minReplicas` / `maxReplicas` | HPA bounds. | `1` / `100` |
| `autoscaling.targetCPUUtilizationPercentage` | CPU utilization target. | `80` |
| `autoscaling.targetMemoryUtilizationPercentage` | Memory utilization target. | `80` |
| `nodeSelector` / `tolerations` / `affinity` | Scheduling controls. | `{}` / `[]` / `{}` |

### CrewAI configuration

| Name | Description | Default |
|------|-------------|---------|
| `crewai.openaiApiKey.value` / `.existingSecret` | OpenAI key, inline or Secret (`openai-api-key`). | `""` |
| `crewai.crewaiApiKey.value` / `.existingSecret` | CrewAI key, inline or Secret (`crewai-api-key`). | `""` |
| `crewai.anthropicApiKey.value` / `.existingSecret` | Anthropic key, inline or Secret (`anthropic-api-key`). | `""` |
| `crewai.azureOpenaiApiKey.value` / `.existingSecret` | Azure OpenAI key, inline or Secret (`azure-openai-api-key`). | `""` |
| `crewai.azureOpenaiEndpoint` / `azureOpenaiApiVersion` | Azure OpenAI endpoint / API version. | `""` / `2024-02-01` |
| `crewai.telemetryEnabled` | Set `CREWAI_TELEMETRY`. | `true` |
| `crewai.logLevel` | Set `LOG_LEVEL`. | `INFO` |
| `crewai.extraEnv` | Extra environment variables (map). | `{}` |

### Persistence

| Name | Description | Default |
|------|-------------|---------|
| `persistence.enabled` | Mount a persistent `data` volume (otherwise `emptyDir`). | `true` |
| `persistence.storageClass` | StorageClass; empty = cluster default. | `""` |
| `persistence.annotations` | PVC annotations. | `{}` |
| `persistence.existingClaim` | Reuse an existing PVC instead of creating one. | `""` |
| `persistence.accessMode` / `size` | Access mode / size for the data PVC. | `ReadWriteOnce` / `512Mi` |
| `persistence.backup.enabled` | Create and mount the RWX backup volume. | `false` |
| `persistence.backup.storageClass` | Backup StorageClass (must support RWX). | `""` |
| `persistence.backup.*` | Same shape as the data volume. | `512Mi` / `ReadWriteMany` |
| `persistence.additionalVolumes` / `additionalMounts` | Extra pod volumes / mounts. | `[]` |

### ArgoCD Image Updater

| Name | Description | Default |
|------|-------------|---------|
| `imageUpdater.namespace` / `argocdNamespace` | CR namespace / ArgoCD app namespace. | `argocd` / `argocd` |
| `imageUpdater.applicationName` / `imageAlias` | App name pattern / image alias (default: release name). | `""` |
| `imageUpdater.forceUpdate` | Force update even if not deployed. | `false` |
| `imageUpdater.helm` / `kustomize` / `writeBackConfig` | Image Updater overrides. | `{}` |

The ImageUpdater CRD uses `argocd-image-updater.argoproj.io/v1alpha1`, the
currently served version, and is only rendered when
`image.autoupdate.enabled=true`.

## Uninstall

```console
helm delete crewai
```

This removes all chart-managed resources. PVCs are not deleted by Helm and
must be removed manually if the data should be discarded.

## License

Copyright &copy; 2025 Raul Patel. Licensed under the Apache License, Version 2.0.
