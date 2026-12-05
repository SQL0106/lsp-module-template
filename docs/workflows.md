# Workflows

本仓库三个 workflow，按功能拆分，全部**不需要任何 secret**：签名密钥首次由 `build.sh` 生成，
之后走 `actions/cache` 复用。

| 文件 | 触发 | 职责 | 产物 |
|---|---|---|---|
| `build.yml` | `push` → `main`；`pull_request`；`workflow_dispatch`；`workflow_call`（被 release 调用） | 装打包工具、准备 platform、编译、**`tools/verify-api.sh` 产物闸门**、上传 artifact | artifact `lsp-module-template-apk`（APK 本体）、`build-logs`、失败时 `build-failure` |
| `release.yml` | `push` tag `v*` / `<数字>-*` | 复用 `build.yml` 出一份包，再发布 GitHub Release | Release 附件 `lsp-module-template-<ver>.apk` |
| `warm-cache.yml` | 仅 `workflow_dispatch`（手动） | 预热 `~/android-platform-zip` 与 `lspmodule.keystore` 两个缓存，不编译不出包 | 无（只写缓存） |

## 依赖的仓库设置

- **Actions 权限**：`release.yml` 需要 `contents: write`（发 Release）。若仓库默认是
  "Read repository contents permission"，要么在 Settings → Actions → General → Workflow
  permissions 改成 "Read and write permissions"，要么保持默认 —— 本仓库已在 `release.yml`
  里显式声明 `permissions: contents: write`，显式声明优先，默认只读也能跑。
- **Fork PR**：`build.yml` 的 `pull_request` 触发在 fork 来的 PR 上只读、无 secret，
  本模板本来就不用 secret，可以正常出包；上传 artifact 也允许。
- **artifact 保留**：APK 30 天、日志 14 天、失败现场 30 天（见各自 `retention-days`）。
  公开仓库的 artifact 会占用 Actions 存储配额，长期保留请自行下调。
- **缓存**：platform zip key `platform-34-ext7_r02-zip-v1`、签名密钥 key
  `lspmodule-keystore-v1`。`warm-cache.yml` 与 `build.yml` 用**同一个 key** 才共享缓存；
  改 key 等于让签名密钥重生成，已安装的旧包必须卸载重装。
- **缓存读写权限**：`push`/`workflow_dispatch` 触发默认有 cache 写权限，`pull_request` 默认只读
  （GitHub 的 cache-mode 默认值）。所以 PR 构建能**复用** main 的签名密钥，但不会写入新缓存。
- **并发**：`build.yml` 的 concurrency 放在 job 级、group 前缀 `build-`；`release.yml` 用
  `release-`。两者分开是为了避免 release 调用 build 时同 group 互相取消。
- **tag 规则**：`v*` 或 `<数字>-*`（例如 `v0.1.0`、`0.1.0-rc1`）。tag 名与
  `AndroidManifest.xml` 的 `versionName` 不强制一致，但建议一致。

## 版本固定（升级时要一起看）

`build.yml` 里这些 action 的主版本号和 `PLATFORM_ZIP` 是钉死的：

- `actions/checkout@v7`、`actions/setup-java@v6`、`actions/cache@v6`
- `actions/upload-artifact@v7` / `actions/download-artifact@v7`（两者必须同主版本）
- `softprops/action-gh-release@v3`
- `platform-34-ext7_r02.zip`（Google 官方 SDK 仓库文件名，换 platform 时要同时改
  `build.sh` 的 `--min-api`/`targetSdkVersion`/`android-34` 目录名）

## 约定

三个 workflow 的共同约定：

- 示例主机名/业务包名统一替换为 `lsp-module-template` / `com.example.*`。
- 硬编码密钥/token → 无（改用 `build.sh` 首次生成 + `actions/cache`）。
- 发布到应用商店的步骤 → 删除；只保留 GitHub Release。
- debug 变体构建 → 删除（模板 `build.sh` 没有 DEBUG 开关，需要时自行加）。

## 首次出包注意

1. 先跑一次 `warm-cache`（可选）：把 platform zip 和 keystore 缓存建好，正式构建更快，
   也能保证签名从第一次就固定。
2. 不跑 `warm-cache` 也可以：`build.yml` 自己会下载 platform、生成 keystore；
   `actions/cache` 的保存步骤在 job 结束时执行（构建失败也会保存已生成的 keystore）。
3. 第一次构建若在**生成 keystore 之前**就失败（例如 apt 装不上 aapt），不会留下密钥，
   修好后重跑即可，不涉及签名变化。