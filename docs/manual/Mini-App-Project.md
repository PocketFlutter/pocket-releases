# 小程序项目配置

本页对应 Pocket Web SDK 0.1.49。一个小程序有自己的工程入口、Guest 清单和发布标识。Studio 的 `multi-app` 模板把启动器和子小程序放在同一工程内，子项目位于 `apps/starter-miniapp/`，由根目录的 `pocket.system.json` 引入。Web、微信、Flutter 和 OTA 都复用同一条 QuickJS 字节码与 PAK 编译链。

| 文件 | 用途 |
| --- | --- |
| `pocket.json` | 工程标识、编译入口、逻辑视口、引擎能力和资源交付。 |
| `manifest.json` | Guest 的能力、权限和内存声明。把它和源码一起维护。 |
| `pocket.editor.json` | Studio 工程及发布配置。旧工程可用 `editor.json`，两者同时存在时读取前者。 |
| `pocket.system.json` | 多应用系统的启动器、子应用目录和预装清单，位于系统工程根目录。 |
| `guest-manifest.json` | 构建产生的 Guest 清单，随 QJBC、PAK 和资产交给宿主或打包器。 |

## 两个最小配置文件

以下工程还需要在同一目录提供 `app.tsx`。如使用多应用目录，根工程的 catalog 项要引用这个子项目的 `pocket.json`，其 `package` 与此处 `id` 一致。

`pocket.json`

```json
{
  "$schema": "https://pocketjs.dev/schema/pocket-2.json",
  "pocket": 2,
  "id": "com.example.notes",
  "title": "便签",
  "version": "1.0.0",
  "engine": {
    "capabilities": { "requires": ["text.layout.native"] }
  },
  "app": {
    "entry": "app.tsx",
    "framework": "solid",
    "viewport": { "fixed": { "logical": [390, 844], "presentation": "native" } }
  }
}
```

`manifest.json`

```json
{
  "$schema": "https://pocketjs.dev/schema/pocket-guest-manifest.json",
  "protocolVersion": 1,
  "capabilities": { "requires": ["text.layout.native"], "optional": [] },
  "permissions": { "optional": [] }
}
```

## `pocket.json` 字段

以下必填项来自锁定的 PocketJS format-2 schema。Studio 模板和 SDK 构建器还处理本页单列的 SDK 扩展字段。部分 schema 字段专用于上游目标解析，直接调用 SDK 的 `build:guest` 时，编译入口、框架和时钟以该命令的行为为准。

| 字段 | 类型、必填与含义 |
| --- | --- |
| `$schema`、`pocket` | 必填，分别固定为 `https://pocketjs.dev/schema/pocket-2.json`、整数 `2`。 |
| `id` | 必填。小写点分应用 ID，至少两段，段首尾只能是小写字母或数字，段内可用连字符。例 `com.example.notes`。同步 Studio 应用 ID 时还须满足其 128 字符上限。 |
| `title` | 必填，面向用户的标题，1–128 字符。 |
| `version` | 必填，语义版本形态，如 `1.0.0-beta.1`。实际发布版本取值见下方。 |
| `author` | 可选，1–128 字符，发布者。 |
| `icon` | 可选，相对工程配置的方形 `.png` 路径，使用正斜杠，禁止绝对路径与 `..` 段。上游编译可用作变体封面，打包可用作默认图标。 |
| `name`、`build` | 兼容字段。系统目录接受非空、至多 128 字符的旧 `name` 和正安全整数 `build`。新项目通过 Editor 配置管理发布 build。 |
| `execution` | 系统目录兼容字段，接受 `"guest"`、`"aot"` 或 `{"class":"guest"}`、`{"class":"aot"}`。系统目录校验后移除该字段。 |
| `engine.capabilities.requires` | 必填，至少一项，数组内不重复。能力 ID 由至少两段以小写字母起始的点分小写字母、数字、连字符组成。声明目标必须提供的能力。 |
| `engine.capabilities.enhances` | 可选，不重复的能力 ID 数组。声明目标可提供的增强能力，省略即没有增强项。 |
| `app.entry` | schema 必填，项目内相对 `.ts` 或 `.tsx` 入口，使用正斜杠，禁止绝对路径、`..` 段。直接 SDK 构建依次读取 `--entry`、该字段，最后回退 `app.tsx`，文件必须存在且位于工程内。 |
| `app.output` | 可选，上游输出名，1–64 字符，形如 `notes-app`，小写字母起始，后续可用数字和连字符分段。SDK `build:guest` 产物统一以 `app` 命名。 |
| `app.framework` | schema 必填，上游允许 `solid`、`vue-vapor`、`octane`。Pocket SDK 0.1.49 的 Guest 构建和模板使用 `solid`。 |
| `app.theme` | 可选，工程内动画主题模块或 JSON 的路径。加载后的主题有 `keyframes[动画名][关键帧][属性]`（字符串或数字）和 `animation[名称]`（字符串，或含必填字符串 `value` 及可选字符串/数字 `loop` 的对象）。 |
| `app.aot`、`app.model` | 可选上游声明，分别为布尔值和 `rust` / `compiled`。前者声明完整 Solid 组件图进入 AOT 视图子集。 |
| `app.recursionLimit`、`app.tickHz` | 上游 schema 分别为正整数（默认 256）和 1–60 整数 Hz（默认 60）。SDK Guest 的时钟使用自己的 `--tick-hz` / `POCKET_TICK_HZ`，详见构建表。 |
| `app.companions` | 可选，上游伴随服务名称列表，默认空。值与 `svcOpen` 中使用的名称一致，1–64 字符、小写字母起始，使用字母、数字和分段连字符，禁止重复。 |
| `app.viewport` | schema 必填，逻辑视口策略。 |
| `app.surfaces`、`app.presentations`、`app.modality` | 可选上游输出表面和设备形态约束，见下。 |
| `app.presentation.style` | 可选 SDK 扩展，控制系统启动器打开该小程序的方式。兼容顶层 `presentation.style`。 |
| `domains.worker` | 可选业务 Worker，见下。 |
| `fonts`、`assets`、`runtimeDeps`、`surfaces.modules` | 可选 SDK 扩展，见资源与依赖部分。 |
| `applet` | 可选上游 Launcher Applet 声明，供该专门目标使用。Studio 子小程序模板无需填写。 |

### 视口、设备形态和启动样式

尺寸统一写为 `[宽, 高]`，两个数均为正整数逻辑像素。设备采样倍率另外配置。

| 路径 | 取值和行为 |
| --- | --- |
| `app.viewport.fixed.logical` | 固定视口分支必填。可写单一尺寸、至少一项且不重复的尺寸优先列表，或含必填 `min`、`max` 的包含边界范围。 |
| `app.viewport.fixed.presentation` | 固定分支必填。上游显示缩放枚举 `native`、`fill`、`fit`、`integer-fit`、`stretch`。也可将 `{ "logical": ..., "presentation": ... }` 直接写入 `app.viewport`。 |
| `app.viewport.dynamic.default`、`.min`、`.max` | 动态分支的默认尺寸必填，最小与最大尺寸可选。`window`、`widget` 属动态策略。两种策略可同时声明，由目标形态选择，提供目标所需分支。 |
| `app.surfaces.auxiliary` | 配置 `app.surfaces` 时必填。`fixed`（单一 `logical` 和 `presentation`）与 `adaptive`（必填 `min`、`max`）二选一。自适应分支使用区间内的目标副屏尺寸。 |
| `app.presentations[]` | 可选非空数组，按顺序匹配首个符合设备形态的入口。每项必填 `id`（输出名格式）、`entry` 和 `modality`。可选 `output`、`viewport`、`surfaces` 和 `capabilities.requires/enhances`，后者追加到应用能力声明。 |
| `app.modality` | 基线入口的设备条件。缺省匹配所有目标。各替代入口的 `modality` 与此字段同结构。 |
| `app.presentation.style` | 小程序打开样式。`sheet` 为底部进入，别名 `modal`、`bottom-sheet`。`page` 为页面推入，别名 `push`。系统构建会去首尾空白并转小写。优先级为单次打开参数、子应用有效配置、SystemUI 全局预设、`sheet`。目录项的 `applications.catalog[].presentation.style` 优先于子应用的 `pocket.json`。 |

`modality` 内各键都可省略。 `screens` 为准确屏幕数（1–2），`touch` 为 `none` / `primary` / `auxiliary` / `any`，`pointer` 为 `none` / `cursor` / `pointer` / `any`。两处 `any` 都要求该输入存在。`buttons` 为布尔值，`analog` 为最少摇杆数（0–2），`text` 为 `osk` / `keyboard`，`orientation` 为 `landscape` / `portrait` / `square`。`minScreen` 和 `maxScreen` 对主屏两轴施加含边界的逻辑尺寸限制。`form` 是非空且不重复的数组，可选 `takeover`、`window`、`widget`、`kiosk`、`embedded`。

**专用 Launcher Applet 的文件额度**只用于该目标。`applet.store.maxBytes` 不会改变 Flutter 容器的 [platform.storage 配额](Mini-App-Storage.md)。上游 `applet` 内必须写 `version: 1`，可选 `summary`（1–120 字符）、`services`（最多 8 个不重复服务名，匹配 `^[a-z][a-z0-9-]{0,31}$`），以及 `store.maxBytes`（配置 `store` 时必填，1 字节–4 MiB 的整数）。Applet 解析另要求 Solid、至多 24 字符标题、符合 320×240 基线的副屏声明、`system.agent` 和专用能力约束。使用 `data.fs` 须配置 `store`，使用 `services` 须声明 `net.http`。

### 业务 Worker

给现有 `pocket.json` 增加以下子树，同时将 `runtime.worker` 和 `net.http` 加入项目的引擎必需能力及 `manifest.json` 的 `capabilities.requires`。Worker 用于计算和 IO，在 UI 与 Worker 间显式传递记录。宿主按编译生成的描述符加载 Worker。

```json
{
  "domains": {
    "worker": {
      "entry": "worker.ts",
      "nodes": [{ "name": "http", "kind": "http" }],
      "channels": [
        { "name": "results", "kind": "ring", "direction": "worker-to-ui", "recordBytes": 64, "capacity": 4 }
      ]
    }
  }
}
```

- `entry`、`nodes` 必填。入口是项目内相对 `.ts` 路径。节点数组允许为空，每项必填 `name`、`kind`，`i2c`、`uart`、`http` 分别要求 `io.i2c`、`io.uart`、`net.http`。是否提供由目标宿主决定。
- `channels` 可省略。每项必填 `name`、`kind`（`snapshot` / `ring`）、`direction`（`ui-to-worker` / `worker-to-ui`）、`recordBytes`（1–1024 字节的整数）及 `capacity`（1–8 个记录的整数）。运行时上限为 8 个资源节点和 8 个 channel。节点和 channel 名称各自以 ASCII 字母起始，可含 ASCII 字母、数字、下划线、点和连字符，1–63 字符。
- HTTP 另需可信宿主配置精确 origin。Flutter 使用 `PocketAppConfig.workerHttpOrigins`，Web 使用可重复的 `--worker-http-origin=https://api.example.com`。微信完整目标拒绝声明业务 Worker 的工程。
- Web 渲染 Worker 使用独立的 `--render-worker` 开关，默认关闭。它要求 Web 宿主打包对应脚本并满足浏览器 `OffscreenCanvas` 和 CSP 条件。

### 资源和依赖

| 路径 | 支持的值 |
| --- | --- |
| `fonts.regular`、`fonts.bold` | 按需指定一个或两个字体。仅接受非空常规 `.ttf` / `.otf` 文件。用相对工程根目录的正斜杠路径，无前后空白、空路径段、`.`、`..` 或盘符，文件禁止用符号链接且解析后必须位于工程内。 |
| `assets.imageDelivery` | `external`（默认）把静态栅格资源以原始压缩文件交付，PAK 内保留引用。`pak` 将静态栅格资源写入 PAK。 |
| `assets.inlineImageMaxBytes` | 非负安全整数，字节，默认 0。`external` 模式下控制小 PNG 内联阈值。 |
| `runtimeDeps.mode` | `inline` 默认随应用编译。`external` 使用 Layer 1 共享 QJBC，目标要有兼容依赖解析器和依赖产物。 |
| `surfaces.modules` | 系统目录的生态模块 ID 数组，声明 `surfaces` 时必填。按 SDK 的模块注册表校验。与 `app.surfaces.auxiliary` 分属不同配置。 |

SDK 单 Guest 预算检查还读取 `assets.profile`、`assets.budget`，也可在 Editor 配置放同名 `assets` 对象。任一 profile 为 `game`，或 Editor 的 `template` 为 `game` 时使用游戏档，其余使用应用档。兼容单 Guest 的 `app.template: "game"`。系统目录清单的 `assets` 扩展只接受 `imageDelivery` 和 `inlineImageMaxBytes`，为系统目录内应用自定义预算时把预算写到该应用的 Editor 配置。

| `assets.budget` 子字段 | `app` 默认 | `game` 默认 |
| --- | --- | --- |
| `maxSingleAssetBytes` | 512 KiB | 4 MiB |
| `maxPakBytes` | 4 MiB | 32 MiB |
| `maxTotalAssetsBytes` | 16 MiB | 128 MiB |
| `maxImageDimension` | 1024 像素 | 4096 像素 |

预算覆盖值须为有限正数，否则使用该档默认值。项目配置覆盖 Editor 同名预算键，两处 `allowlist` 会合并。 `allowlist` 是资源相对路径列表，使匹配文件跳过该扫描及资产总量统计，例如 `assets/splash.png`。 `strict: true` 将违规升级为错误。应用档的 release 构建也将违规计为错误，其他组合默认警告。预算中的 PAK 上限、Guest 内存准入和 OTA 包上传的上限各自生效。

## `manifest.json` 与产物

| 字段 | 类型、默认与限制 |
| --- | --- |
| `$schema`、`protocolVersion` | 模板写入 `https://pocketjs.dev/schema/pocket-guest-manifest.json` 和整数 `1`。OTA 打包另有自己的 `protocol` 参数。 |
| `capabilities.requires`、`capabilities.optional` | 必需和可选能力名的数组，省略时为空。宿主据此校验所需能力并限制 Guest 调用。具体实现与授权仍由宿主提供。 |
| `permissions.requires`、`permissions.optional` | 必需和可选权限名的数组，省略时为空。权限声明供宿主授权和检查，系统权限须由目标平台正常请求。 |
| `memory.heapLimitBytes` | 可选整数，64 KiB–2 GiB，为单 realm 的 QuickJS 堆上限，含 PAK 的堆内副本。缺省 native 兼容额度是 16 MiB 基础堆加 PAK 大小。宿主仍可施加更低的准入上限。 |
| `memory.maxPakBytes` | 可选整数，1 字节–512 MiB，限制装载的 PAK 大小。省略时继承宿主策略。显式申请的内存额度受宿主允许值约束。 |
| `version`、`build` | 旧工程的发布标识回退字段，分别是非空版本字符串、正安全整数。 |
| `id` | 可选兼容字段。Guest 构建可将它用于构建报告标识，项目与系统目录的包 ID 使用 `pocket.json.id`。 |
| `runtimeDependencies`、`resourceDependencies` | 宿主读取的依赖映射，键和值都为去空白后非空的字符串。构建共享依赖时由工具生成对应映射。 |
| `worker`、`domains.worker`、`fonts` | Worker 准入、Worker 声明副本及字体交付元数据由构建写入 `guest-manifest.json`。修改业务 Worker 或字体时更新 `pocket.json`。 |

Dart 宿主接受 `required` 作为 `requires` 的兼容拼写。跨构建和打包统一用 `requires`。宿主能力名最多 128 字符，权限名最多 64 字符。宿主读取的名称由 ASCII 字母、数字、下划线和连字符组成，可用点连接多个非空段。宿主去重，重复出现在必需和可选列表时以必需为准。`memory` 对象只接收上述两个字段。

构建时先选含有 `version` 或 `build` 的第一份源配置，顺序为 Editor 配置 → `pocket.json` → `manifest.json`，缺失的对应字段使用 `0.1.0` 或 `1`。选定一份后不会从下一份补齐。生成清单会写入实际版本、build 与字体交付信息，加入必需的 `text.layout.native`，并在构建 Worker 后加入必需的 `runtime.worker`。Studio 在成功构建后提交 build 编号，首次为 1，后续每次成功构建加一。历史工程可继承已提交的编号。

## 将小程序加入系统目录

在系统工程的 `pocket.system.json` 中添加子项目。以下是一个目录项，外层的 `applications.catalog` 仍须包含启动器：

```json
{
  "package": "com.example.notes",
  "manifest": "apps/notes/pocket.json",
  "required": true,
  "presentation": { "style": "page" },
  "memoryPolicy": "UI_MINI"
}
```

把 `com.example.notes` 同时加入 `installation.installedPackages`。系统配置中的 `applications.backgroundExecution` 填 `"suspend"`。当前运行时会拒绝 `"continue"`。完整的启动器、子应用、内存授权与 Flutter 注册示例见[小程序宿主与运行策略](Mini-App-Host.md)。

## 构建与目标

以下命令在 SDK 目录执行。项目内生成的 npm scripts 也可调用同一套工具。

```sh
npm run build:guest -- --project-root=/path/to/notes --outdir=/path/to/guest --mode=release
npm run build:web -- --project-root=/path/to/notes --outdir=/path/to/web
```

| 目标 | 参数及输出 |
| --- | --- |
| Guest | 必填 `--project-root`、`--outdir`。可选 `--entry`、`--tick-hz`（1–120 整数 Hz，参数 > `POCKET_TICK_HZ` > 60）、`--density`（1–4 整数倍，默认 1）、`--mode=dev\|release`（读取 `POCKET_BUILD_MODE`，其余默认 dev）。生成 `app.qjbc`、`app.bytecode.json`、`app.pak`、`guest-manifest.json`、散装 `assets/`，有业务 Worker 时另有 Worker 字节码和元数据。 |
| Guest 资源选项 | `--image-delivery=external\|pak`（别名 `--external-images` / `--pak-images`）、`--inline-image-max-bytes=N`、`--shared-sdk-deps=inline\|external` 覆盖同名项目设置。可选 `--copy-assets-to=DIR` 复制宿主资产，`--keep-source=FILE` 保留诊断 JS。`--no-bake-fonts` 为默认效果。 |
| Web | `build:web` 必填工程和输出目录（空目录）。支持 `--entry`、`--tick-hz`、`--density`、`--engine`、`--runtime`、`--live2d-core`、可重复的 `--worker-http-origin` 和 `--render-worker` / `--no-render-worker`。产物包括 WASM、浏览器 runtime、QJBC、PAK、`pocket.config.json`。附带 Live2D 模型时需提供本地授权的 Cubism Web Core。 |
| 微信 | `build_wechat.ts` 要求 `--project-root` 和 `--outdir`，可选 `--entry`、`--tick-hz`、`--density`（1–4，默认 4）。生成微信宿主工程，主包与压缩引擎受 2 MiB 包限制。可读取本地多应用系统目录。 |
| Flutter | 使用 Guest 产物，单应用可复制到宿主资产目录，多应用使用 system 构建流程生成目录与资产。默认宿主路径是 `assets/app.qjbc`、`assets/app.pak` 与 `assets/guest-manifest.json`。目标能力、插件和权限由宿主配置。 |

## OTA 打包

调用 SDK 的 `scripts/package_update.ts package` 时必填应用 ID、版本、非负安全整数 build、PAK、签名密钥文件，以及两个二选一组。入口选择 `--bytecode` 或兼容 `--js`，输出选择 `--out` 或 `--deploy-root`。`--deploy-root` 还需 `--host-version`，可设 `--route-version`。QJBC 产物配套使用 `--entry-format quickjs-bytecode`、`--runtime-abi` 和生成的 `--guest-manifest`。 `protocol` 与 `minHostVersion` 是正安全整数。CLI 支持 `--protocol`、`--min-host-version`，默认均为 1。

- 初装归档默认 `bundle.7z`。用 `--bundle-format 7z` 或 `--bundle-format zip` 设置归档格式，`--no-bundle` 可省略首装归档。
- 默认将散装资源收入首装归档。`--max-bundle-asset-bytes BYTES` 接受正安全整数，将大小达到该阈值的散装文件移出首装归档，仍保留在版本索引中。`--bundle-all-assets` 强制包含散装资源。`--asset-groups FILE` 可先交付 boot 资源组。
- `--signed-at UNIX_SECONDS` 可指定非负安全整数 UTC 秒，默认取当前时间。 `--asset-dir` 指定散装资源目录，`--asset-prefix` 为其加安全相对前缀。可重复 `--network-asset` 与 `--network-pak-key` 将指定散装资源与 PAK 内容块移出首装归档。
- 默认发布准入上限为签名清单 4 MiB、入口 16 MiB、单文件与 PAK 各 256 MiB、文件总计 768 MiB、Worker 字节码 64 MiB。Guest 还有其自身的内存限制。更新产物与分片由打包器生成。

[项目与 Studio](Project-and-Studio.md) · [运行时与目标平台](Runtime-and-Targets.md) · [部署与更新](Deployment-and-Updates.md) · [SDK 官方依赖热更](Runtime-Deps-Hot-Update.md)

[项目模板](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/PROJECT_TEMPLATES.md) · [构建工具参考](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/TOOLING_API.md)
