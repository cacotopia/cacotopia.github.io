# cacotopia.github.io

## charts

Helm charts for kubernetes.

[https://cacotopia.github.io/charts/](https://cacotopia.github.io/charts/)

```bash
helm repo add cacotopia https://cacotopia.github.io/charts/
helm repo update
helm search repo cacotopia
```

## Repository layout

```text
.nojekyll                  # 关闭 Jekyll，Pages 直接静态托管（制品与页面原样发布）
index.html                 # 仓库落地页（chart 目录，由脚本从 index.yaml 生成，勿手改）
scripts/
  generate_index_html.py   # 落地页生成器，纯标准库；--check 用于 CI 漂移检查
charts/
  index.yaml              # chart 索引（由 chart-release workflow 自动生成）
  artifacthub-repo.yml    # Artifact Hub 元数据，必须与 index.yaml 同级
  <name>-<version>.tgz    # 打包制品（由 CI 生成并提交）
  <name>/                 # chart 源码，每个 chart 一个目录
    Chart.yaml
    values.yaml
    templates/
    ci/                   # 可选：helm lint/template 使用的测试值
.github/workflows/
  chart-ci.yml            # PR/push 校验：版本递增检查 + lint + template + kubeconform + 落地页漂移检查
  chart-release.yml       # 合入 master 后自动打包、合并索引、刷新落地页并提交
```

## Artifact Hub

在 [Artifact Hub 控制面板](https://artifacthub.io/control-panel/repositories)
用 GitHub 账号登录后 Add repository：Kind 选 Helm，URL 填
`https://cacotopia.github.io/charts/`。注册后把分配的 `repositoryID`
回填到 [charts/artifacthub-repo.yml](charts/artifacthub-repo.yml)（该文件必须与
`index.yaml` 同级，否则 verified publisher 校验无法通过），下次仓库处理时
自动获得认证标识与 chart 搜索、版本历史、README 渲染的对外门面。
HTTP helm 仓库仅在 `index.yaml` 变化时才会重新处理，需要立即生效时在控制面板手动 Retry。

历史 chart 仅保留 tgz 制品，其 `index.yaml` 条目仍指向阿里云 OSS；
新 chart 的制品由 GitHub Pages 直接托管，条目指向 `cacotopia.github.io`。

## Develop a chart

```bash
# 新建 chart
helm create charts/myapp

# 本地校验（有 ci/ 测试值时 lint 会自动加载）
helm lint charts/myapp
helm template myapp charts/myapp

# 如果模板包含必填值校验（如 openclaw 的 gatewayToken），
# 在 charts/myapp/ci/test-values.yaml 中提供测试值
```

提 PR 后 `chart-ci` 自动校验：改动的 chart 必须递增 `version`，并通过
`helm lint`、渲染（固定 kubeVersion 1.32）与 kubeconform schema 校验
（Velero/Flux 等 CRD 自动跳过），同时检查 `index.html` 是否与索引保持同步；
合入 master 后 `chart-release` 自动完成
`helm package` → `helm repo index --merge` → 刷新落地页 → 提交制品、索引与页面，
GitHub Pages 自动生效。

## Release a new version

1. 修改 `charts/<name>/Chart.yaml` 中的 `version`（必须递增，不可重复发布）
2. 提 PR，通过 CI 后合入 master
3. workflow 自动发布，无需手工打包或上传 OSS

也可以在 GitHub Actions 页面手动触发 `chart-release`（workflow_dispatch）。
