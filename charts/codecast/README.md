# Codecast 部署到 Kubernetes —— 分析与自制 Helm Chart

> 结论先行：Codecast 官方只提供 Railway 一键模板和单机 Docker Compose，没有 Helm Chart。但它是 MIT 协议、后端自托管（self-hosted Convex），完全可以落到 K8s。核心是 **5 个服务 + 1 次初始化**：PostgreSQL → Convex Backend（有状态）→ Caddy Proxy → Web，外加 Dashboard 和 bootstrap Job。本目录给出一套可直接 `helm install` 的社区 Chart，已通过 `helm lint` 与 `helm template` 校验。

---

## 1. 官方架构与 K8s 映射

Codecast 的"云"部分其实只有一个强状态后端：**自托管的 Convex**（实时数据库 + auth + serverless functions + 全文搜索）。Convert 后又依赖 PostgreSQL 做底层存储，前面挂一个定制 Caddy 做统一网关；Web 是一个 Vite SPA + Hono SSR server；`cast` CLI daemon 跑在每个开发者的机器上，**不需要部署到 K8s**。

| 组件 | 官方载体 | 端口 | K8s 资源 | 镜像 | 必需 |
|---|---|---|---|---|---|
| PostgreSQL | 独立 compose 项目 | 5432 | StatefulSet + headless Service | `postgres:16-alpine` | ✅ |
| Convex Backend | Railway / compose | 3210(api) / 3211(site) | StatefulSet + Service | `ghcr.io/get-convex/convex-backend@sha256:69885bae…` | ✅ |
| Caddy Proxy | Railway 服务 / compose | 80 | Deployment + Service + ConfigMap | `caddy:2-alpine` | ✅ |
| Web Dashboard | Railway 服务 | 3000 | Deployment + Service | 自建 `codecast-web` | ✅ |
| Convex Dashboard | Railway 服务 | 6791 | Deployment + Service | `ghcr.io/get-convex/convex-dashboard:46bcfa00…` | ⭕ 运维用 |
| Bootstrap（JWT/env/deploy/setStaff） | 手动命令 | — | Job（post-install hook） | `oven/bun:1.4.4` | ✅ 首次 |
| 存储 GC | 手动脚本 | — | CronJob | `python:3.12` | ⭕ 长期运行建议开 |

请求链路：

```
浏览器 / CLI / 手机
      │  https
      ▼
┌─────────────────┐      Ingress（TLS 终结）
│  convex 域名     │──────────────┐
└─────────────────┘              ▼
┌─────────────────┐        ┌──────────┐   /http 前缀   ┌───────────────┐
│  web 域名        │───────→│  Caddy   │───────────────→│ Convex Backend│──→ PostgreSQL
└─────────────────┘        │  Proxy   │   3210         │  (StatefulSet)│
                           └──────────┘                └───────────────┘
                                │ 其余查询/订阅/mutation   │ /convex/data PVC
                                └────────────────────────→┘
```

域名分流是关键：**convex 域名**承接所有 API/认证/CLI/Webhook（走 Caddy 代理），**web 域名**只服务前台页面。两者可以在同一 Ingress 里用两条 rule 区分。

---

## 2. 部署的难点与官方坑（Chart 已逐条处理）

| # | 坑 | 后果 | Chart 中的处理 |
|---|---|---|---|
| 1 | **Caddy 默认只路由 `/.well-known/*` 和 `/api/auth/*`** | GitHub App、Webhook、CLI、公开页全部 404 | ConfigMap 内置官方 `infra/convex-proxy/Caddyfile`，路由 6 类 HTTP action 到 3210 并加 `/http` 前缀 |
| 2 | **不要走 3211** | 3211 是 backend 内置 dev proxy，并发被限为 4，CLI/登录/Webhook 会排队阻塞 | 所有 upstream 固定指向 `convex:3210` |
| 3 | **`POSTGRES_URL` 必须带 `?sslmode=disable`** | 后端拿 CA 当服务端证书握手失败，容器 restart loop | 模板强制拼 `sslmode=disable`，并设 `DO_NOT_REQUIRE_SSL=true` |
| 4 | **URL 不带数据库名** | Convex 会自行追加 instance name | 模板不写 path |
| 5 | **事务限制是"非默认值"** | 沿用默认(32000行/16MB/1s)能正常启动，但特定查询在运行时才失败，看起来像数据损坏 | values 默认写入官方生产值：128000 行 / 100MB / 3s |
| 6 | **JWT keypair 必须生成** | 没有 `JWT_PRIVATE_KEY` 任何登录都失败 | bootstrap Job 用 node crypto 生成 RSA-2048 并 `env set JWT_PRIVATE_KEY/JWKS` |
| 7 | **`deploy.sh` 而非 `npx convex deploy`** | 从落后 origin/main 的树推送会删除部署里更新的函数 | Job 先 `git clone --depth 1 main`，再执行 `deploy.sh` |
| 8 | **admin key 生成时机** | 无 key 则所有 `convex` CLI 命令（含初始化）失败 | 独立 `admin-key` Job + 回填 Secret 的两步流程 |
| 9 | **镜像静默升级** | 官方曾遇 `:latest` 两次未通知升级致故障 | backend 镜像按 digest 锁定（与官方生产一致） |
| 10 | **后端 blob 永不自动删除** | 官方实例一年累积 459GB 磁盘 | 提供可选 storage GC CronJob（默认 dry-run） |
| 11 | **ulimit nofile 默认 1024** | ~1000 并发连接时 EMFILE 拒绝服务 40 分钟 | `setNofile.enabled` 开关（特权 initContainer） |
| 12 | **Vite 的 `VITE_*` 在构建时固化** | 运行期改 `VITE_CONVEX_URL` 环境变量无效 | README 说明构建注入 / 运行时 envsubst 两种方案 |

---

## 3. 使用步骤

### 3.1 前置条件

- K8s 1.24+，有 Ingress Controller（如 nginx）与（可选）cert-manager
- 一个命名空间、两个域名（`convex.example.com` / `codecast.example.com`）指向 Ingress
- 自行构建 Web 镜像并推送到你的 registry（官方不提供 Web 镜像）
- `helm` 3.x

### 3.2 构建 Web 镜像（官方无现成镜像）

在官方仓库根目录：

```bash
# 注入你的 Convex 域名（Vite 构建时固化）
export VITE_CONVEX_URL=https://convex.example.com
docker build -t your-registry/codecast-web:latest -f packages/web/Dockerfile .
docker push your-registry/codecast-web:latest
```

> 若官方仓库的 `packages/web/Dockerfile` 未接收 `VITE_CONVEX_URL` 构建参数，可用多阶段构建在 `bun run build` 前 `ENV VITE_CONVEX_URL=...`。若想运行期改域名，镜像内加一个 entrypoint：用 `envsubst` 把占位符写进 `dist/index.html` 再启动 Hono server。

### 3.3 准备 values

```bash
cp values.yaml my-values.yaml
# 至少修改：
#   domain.convex / domain.web
#   convex.backend.instanceSecret   (openssl rand -hex 32；迁移现有实例必须原样保留)
#   postgres.auth.password
#   web.image.repository
#   bootstrap.adminEmail
```

### 3.4 安装（分两阶段，因为 admin key 需后端启动后生成）

```bash
# 阶段一：先部署基础设施 + backend + proxy + web
helm install mycast ./codecast-helm -n codecast --create-namespace -f my-values.yaml

# 获取 admin key（admin-key Job 用 backend 镜像跑 generate_admin_key.sh）
kubectl -n codecast logs job/mycast-codecast-admin-key

# 阶段二：把 key 回填 my-values.yaml 的 convex.backend.adminKey，upgrade 触发 bootstrap
helm upgrade mycast ./codecast-helm -n codecast -f my-values.yaml

# 观察初始化
kubectl -n codecast logs -f job/mycast-codecast-bootstrap
```

### 3.5 客户端接入

每台开发机执行（写 `~/.codecast/config.json`）：

```bash
cast config convex_url https://convex.example.com
cast config web_url https://codecast.example.com
cast auth
cast start && cast setup
```

之后 `claude` / `codex` / `cursor` 等 session 会自动出现在收件箱。

---

## 4. 关键配置参考（全部来自官方）

### 4.1 Convex Backend 环境变量（已内置模板）

| 变量 | 值 | 说明 |
|---|---|---|
| `CONVEX_CLOUD_ORIGIN` / `CONVEX_SITE_ORIGIN` | `https://convex.<域>` | 后端对外 URL，必须与 Ingress 一致，否则 JWKS/OAuth 失败 |
| `INSTANCE_NAME` / `INSTANCE_SECRET` | Secret | 迁移时原样保留，否则凭据全失效 |
| `POSTGRES_URL` | `postgresql://…:5432?sslmode=disable` | 不带库名 |
| `TRANSACTION_MAX_READ_SIZE_ROWS` | 128000 | 默认 32000 |
| `TRANSACTION_MAX_READ_SIZE_BYTES` | 104857600 | 默认 16MB |
| `DATABASE_UDF_USER_TIMEOUT_SECONDS` | 3 | 默认 1s |
| `MAX_ARCHIVE_CACHE_SIZE_BYTES` | 17179869184 | 搜索段缓存 16GiB |
| `DOCUMENT_RETENTION_DELAY` | 432000 | 5 天，降 MVCC 膨胀 |
| `INDEX_RETENTION_DELAY` | 3600 | 1 小时，避免索引墓碑堆积 |
| `APPLICATION_MAX_CONCURRENT_*` | 64 | 查询/变更/V8/Node 动作并发 |
| `RUST_LOG` | `info,tantivy=error` | 抑制损坏索引的告警洪水 |

### 4.2 Convex 应用层环境变量（bootstrap Job 用 `convex env set` 写入）

`SITE_URL`(必填)、`JWT_PRIVATE_KEY`/`JWKS`(必填)、`RESEND_API_KEY`(密码重置)、`AUTH_GITHUB_ID/SECRET`、`AUTH_APPLE_ID/SECRET`、`ANTHROPIC_API_KEY`(AI 摘要)、`OPENAI_API_KEY`(embeddings)、`GITHUB_APP_*`(PR 集成)、`GITHUB_WEBHOOK_SECRET` 等。全部收敛在 `values.yaml` 的 `bootstrap.appEnv`。

### 4.3 Caddy 代理路由表

| 路径 | 处理 | 用途 |
|---|---|---|
| `/.well-known/*` | `/http` 前缀 → 3210 | JWT 验证的 JWKS |
| `/api/auth/*` | `/http` 前缀 → 3210 | OAuth 回调 |
| `/api/github-app/*` | `/http` 前缀 → 3210 | GitHub App 安装/回调 |
| `/api/webhooks/*` | `/http` 前缀 → 3210 | GitHub/Linear/Slack/Sentry webhook |
| `/api/public/*` | `/http` 前缀 → 3210 | 免登录公开仓库页 |
| `/cli/*` | `/http` 前缀 → 3210 | 所有 CLI/daemon 端点 |
| `/api/storage/*` | 直连 3210 | 文件，覆盖为 immutable 缓存头 |
| 其他 | 直连 3210 | query/mutation/subscription/deploy |

---

## 5. Chart 文件清单

```
codecast-helm/
├── Chart.yaml
├── values.yaml                          # 全部可调参数（含官方生产调优值）
├── templates/
│   ├── _helpers.tpl                     # 命名/镜像/Secret 辅助函数
│   ├── secret.yaml                      # INSTANCE_SECRET / admin key / PG 密码
│   ├── configmap-proxy.yaml             # 官方 Caddyfile 路由
│   ├── configmap-bootstrap.yaml         # 初始化脚本（JWT/env/deploy/setStaff）
│   ├── postgres.yaml                    # StatefulSet + headless Service + PVC
│   ├── convex-backend.yaml              # StatefulSet + Service + PVC + 探针
│   ├── proxy.yaml                       # Deployment + Service
│   ├── web.yaml                         # Deployment + Service
│   ├── dashboard.yaml                   # 可选 Convex Dashboard
│   ├── ingress.yaml                     # 双域名分流 + TLS
│   ├── bootstrap-job.yaml               # 初始化 Job + admin-key Job（hooks）
│   ├── storage-gc.yaml                  # 可选 blob GC CronJob
│   └── NOTES.txt
├── README.md                            # 本文档
```

校验状态：`helm lint .` 通过；`helm template mycast .` 渲染 16 个资源、无报错。

---

## 6. 未覆盖 / 需你按实际补齐的部分

- **LiveKit（Calls 语音转写）**：官方自托管文档把它列为可选功能，需要独立的 LiveKit server + Redis。本 Chart 未内置。若启用 Calls，按官方 Step 5 补 LiveKit 部署并在 `bootstrap.appEnv` 里加对应的 `LIVEKIT_*` 变量。
- **对象存储 R2/S3（媒体、通话录音）**：需自建 MinIO 或云 S3，bucket 名与 `R2_REGION` 等按官方 Step 6/7 填。
- **管理员密钥回填**：admin-key Job 输出需人工回填一次（helm hook 无法把 Job 输出自动写回 values，这是 Convex 自托管的固有两步）。
- **storage-gc.py**：官方脚本假设 compose 的 `/srv/convex/data/storage` 路径，K8s 下需按 PVC 挂载点改路径后放入 ConfigMap。
- **Web 镜像**：官方仓库不含预构建镜像，需自行构建（见 3.2）。

参考来源：[官方文档](https://codecast.sh/documentation) · [GitHub 仓库](https://github.com/codecast-sh/codecast) · [Self-Hosting 指南](https://github.com/codecast-sh/codecast/blob/main/docs/SELF-HOSTING.md) · `infra/convex-host/*`（生产 Compose/.env/Caddyfile）
