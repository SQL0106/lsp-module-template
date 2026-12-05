# LSP Module Template

一个最小、可直接改名复用的 **libxposed API 102** LSPosed 模块模板。只保留一个占位 hook，
不含任何业务代码；构建不依赖 Gradle，用 `aapt` + `d8` + `zipalign` + `apksigner` 手工出包，
CI 在 GitHub Actions 上跑。

## 0. 开工三行

- **读的源**：`libxposed/api` 102.0.0 的 `package-info.java` 与 `XposedInterface` /
  `XposedModuleInterface`（并用 `libs/libxposed-api-102.jar` 的 `javap` 复核签名）；
  `libxposed/example` 的 `ModuleMain.java` 与 `META-INF/xposed/*`；社区模板
  `luolong47/Lsposed-module-template`、`ChaliceChore/Lsposed-Module-Template`、
  `YorkPulitzer/LSPosed-Module-Template` 作对照（结论见下一节）。
- **要点**：API 102 模块 = `META-INF/xposed/java_init.list`（入口类）+ `module.prop`
  （`minApiVersion`/`targetApiVersion`=102、`staticScope`、`autoHotReload`）+ `scope.list`
  （作用域）；hook 用 `hook(executable).intercept(Hooker)` 的 OkHttp 风格 chain；
  不再使用 legacy `de.robv.android.xposed`，也不写 `assets/xposed_init`。
- **本模板做法**：官方 example 已经写对的入口/元数据/hook/热重载写法直接照抄并注明来源；
  它没覆盖的（aapt/d8 构建脚本、6 项产物闸门、keystore 缓存、CI）由本模板补充，取舍见 §1。

## 1. 来源对照

| 来源（公开仓库/文件） | 用了什么 | 没用什么 / 为什么 |
|---|---|---|
| `libxposed/api` `package-info.java`（102.0.0） | `module.prop` 键位与语义、`java_init.list` 格式、scope 注入所有进程且必须过滤、`detach()` 停多余进程、hook 模型、“`onModuleLoaded()` 前不做初始化”、热重载只支持单入口 | —（这是 API 事实的唯一真源） |
| `libxposed/example` `app/.../ModuleMain.java` | 入口类骨架、`onModuleLoaded`/`onPackageLoaded` 结构、`hook(m).intercept(chain -> …)`、`onHotReloading` 返回 `true`、`onHotReloaded` 里遍历 `getOldHookHandles()` 并 `unhook()` | Activity/App UI、Kotlin 入口（它的 `java_init.list` 指向 `ModuleMainKt`）、Gradle；它用 String 传代，本模板按任务用 Bundle |
| `libxposed/example` `META-INF/xposed/*` | 三件套文件名、一行一条的格式、`staticScope=true` / `autoHotReload=true` 写法 | `minApiVersion=101`（模板按任务写 102）、它的 `scope.list`（`com.android.settings`） |
| `libxposed/example` `AndroidManifest.xml` | `<application android:label=… android:description=…>` 的形态（模块名/描述走普通资源属性，不写 xposed 元数据） | activity / theme / App 类（模板没有 UI），只额外加 `package=` 供 aapt 使用 |
| `luolong47/Lsposed-module-template` | README 的改名四步（包名 → 目录 → `java_init.list` → `scope.list`），以及“入口类继承 XposedModule”的结构 | 它的 Java 代码：`targetApiVersion=100`、`XposedModule(base, param)` 构造器、`onSystemServerLoaded`、`@XposedHooker`/`@BeforeInvocation` 都是 API 100 写法，照抄在 102 上编译/运行会失败；`scope.list` 的 `system` 也不适用于普通 app |
| `ChaliceChore/Lsposed-Module-Template` | 佐证 102 的两种写法：`onPackageReady` + remote preferences（高级形态）、以及用 `ActivityThread.currentApplication()` 取宿主（本模板用 `currentActivityThread().getApplication()`，同一条路，未复制其 GPL-3.0 代码） | Compose 设置 UI、Gradle 里生成 `module.prop` 的 task、`id=/name=/version=/author=` 等键（`META-INF/xposed/module.prop` 只需要 min/target/staticScope/exceptionMode/autoHotReload） |
| `YorkPulitzer/LSPosed-Module-Template` | 无（只作反例核对） | 它是 legacy：`de.robv.android.xposed.IXposedHookLoadPackage` + `assets/xposed_init`，102 明确禁止 |

## 2. 目录结构

```
AndroidManifest.xml                 # 普通 app 清单，不写 xposed 元数据
build.sh                            # aapt/d8/zipalign/apksigner 出包；--keystore-only 只生成密钥
libs/libxposed-api-102.jar          # 编译期依赖，运行期由框架提供
module/META-INF/xposed/module.prop  # API 版本 / staticScope / exceptionMode / autoHotReload
module/META-INF/xposed/java_init.list  # 入口类全名（一行）
module/META-INF/xposed/scope.list   # 作用域包名（一行一个）
res/values/strings.xml              # app_name / app_desc（= 模块名 / 模块描述）
src/com/example/lspmodule/HookEntry.java  # 入口 + 占位 hook（≤150 行）
tools/verify-api.sh                 # 产物闸门：6 项，确认是 API 102 模块
.github/workflows/{build,release,warm-cache}.yml
docs/workflows.md                   # workflow 触发/职责/仓库设置
```

## 3. 改名清单

把下面 6 处从 `com.example.*` 改成你自己的；其余文件不用动。

| # | 改哪里 | 现在是什么 | 改成 |
|---|---|---|---|
| 1 | `module/META-INF/xposed/scope.list` | `com.example.targetapp` | 你的**目标应用包名**（要 hook 的那个 app） |
| 2 | `AndroidManifest.xml` 的 `package=` | `com.example.lspmodule` | 你的**模块包名**（例：`com.yourname.mymodule`） |
| 3 | `src/com/example/lspmodule/` 目录 + `HookEntry.java` 的 `package` 行 | `com.example.lspmodule` | 与第 2 项一致（目录也要跟着改） |
| 4 | `module/META-INF/xposed/java_init.list` | `com.example.lspmodule.HookEntry` | **入口类全名**；类名/包名改了必须同步，否则框架找不到入口 |
| 5 | `res/values/strings.xml` 的 `app_name` / `app_desc` | `LSP Module Template` / 模板描述 | 管理器里显示的**模块名**与描述 |
| 6 | `HookEntry.java` 的 `TARGET_PKG` / `TARGET_CLASS` / `TARGET_METHOD`（以及 `TAG`） | `com.example.targetapp` / `…MainActivity` / `onCreate` / `LspTemplate` | 真实目标包、类、方法；`TAG` 改成好搜的日志前缀 |

改名后必做：`grep -rn "com.example" .` 应只剩 README 里的示例；
`grep -c "com.example.lspmodule" module/META-INF/xposed/java_init.list` 应为 1。
另外 `AndroidManifest.xml` 的 `versionName` 决定产物名，改版本时只改这里。

## 4. 构建流程

```
push 到 main
  → GitHub Actions: build.yml（装工具 → 准备 platform → build.sh → verify-api.sh → 上传 artifact）
  → Actions 页面 / 该次 run 的 Artifacts 下载 lsp-module-template-apk
  → adb install -r lsp-module-template-<ver>.apk        # 升级安装用 -r
```

本地不装 Android SDK 也能开发，但要出包必须有 `aapt`/`zipalign`/`apksigner`/`d8`：
`ANDROID_SDK_ROOT=<sdk> ./build.sh`，产物在同一目录。签名密钥 `lspmodule.keystore` 不在仓库里，
首次运行 `build.sh` 或 `warm-cache.yml` 时生成，之后由 `actions/cache` 复用 —— **密钥换了就必须
先卸载再装**，否则 `install -r` 会报签名不一致。

CI 触发、缓存 key、需要的仓库设置见 [`docs/workflows.md`](docs/workflows.md)。
打 tag（`v*` 或 `<数字>-*`）会走 `release.yml` 直接发 GitHub Release。

## 5. 安装与启用（重要）

- 本模板**不包含也不安装任何「管理器」APK**。LSPosed 本体是 Magisk/Zygisk 模块，管理器由框架
  自带；不要再单独装旧式管理器或把 manager.apk 当模块装。
- 模块装上后是**禁用状态**，作用域虽然由 `scope.list` 静态声明，但**启用开关必须由设备主人
  在管理器里手动打开**（本模板不自动启用、不写 LSPosed 数据库、不调用 `lspctl`）。
- 启用后**重启目标应用**（或重启手机）才会注入；之后更新模块 APK 可以靠热重载，不必重启。
- 非目标进程会调用 `detach()`（见 `HookEntry` 第 2 步）：`package-info.java` 明确建议不需要的
  进程尽早摘掉，避免继续收到回调。

## 6. 热重载与 module.prop

`module.prop`（Java Properties 格式）的键：

| 键 | 值 | 作用 |
|---|---|---|
| `minApiVersion` | `102` | 最低框架 API；写 82 会被当 legacy 模块 |
| `targetApiVersion` | `102` | 目标框架 API；决定可用的接口集合 |
| `staticScope` | `true` | 作用域只由 `scope.list` 决定，管理器 UI 不允许用户改选 |
| `exceptionMode` | `protective` | hook 抛异常时按保护模式处理（默认就是 protective，可省略） |
| `autoHotReload` | `true` | 模块 APK 更新时框架尝试热重载；缺这行或 `false` 就退回 force-stop |

热重载流程（API 102，只支持**恰好一个** Java 入口）：

1. 模块 APK 更新 → 框架调用旧代码的 `onHotReloading(param)`。模板把代数写进
   `param.setSavedInstanceState(Bundle)` 并 `return true`（返回 `false` = 拒绝热重载）。
2. 框架卸载旧代、换新 classloader、**不重放** `onModuleLoaded`，调用 `onHotReloaded(param)`。
3. 模板从 `param.getSavedInstanceState()` 读回代数、unhook `getOldHookHandles()` 里的旧 handle，
   再从 `ActivityThread` 重新解析宿主 classloader，重新装 hook。
4. 自己的线程/监听器/文件 observer 必须在 `onHotReloading` 里停掉，否则旧代资源泄漏 ——
   模板没有这类资源，加功能时记得补。

## 7. 产物校验

构建后、上传前会跑 `tools/verify-api.sh <apk>`，6 项全 PASS 才上传：

1. dex 中无 `de.robv.android.xposed`（legacy API）
2. 无 `assets/xposed_init`
3. `META-INF/xposed/java_init.list` 非空
4. `module.prop` 声明 API 102
5. `scope.list` 至少一条
6. `autoHotReload=true`

本地也可以直接跑：`./tools/verify-api.sh lsp-module-template-0.1.0.apk`。

## 8. 许可与依赖

`libs/libxposed-api-102.jar` 是 [libxposed/api](https://github.com/libxposed/api) 的编译期 API
（Apache-2.0），仅用于编译，运行期由 LSPosed 框架提供。替换成自己编译的同版本 jar 也可以。