# 项目与 Studio

小程序配置可按生效位置查阅[小程序项目与能力声明](Mini-App-Project.md)、[宿主与运行策略](Mini-App-Host.md)和[存储上限与签名目录](Mini-App-Storage.md)。

准备升级已有 App 或 Game 时，先按[旧项目升级与性能优化](Optimize-Existing-Projects.md)保留可复测的旧版本，再切换 SDK 和宿主。

`app` 是页面与表单的起点，`game` 提供游戏场景、输入和帧循环，`multi-app` 生成 SystemUI 容器和可发现的示例子应用。三者共享固定版本的编译工具。新建项目后先读项目的 `AGENTS.md`，再沿生成的入口扩展功能。

## 项目文件与日常命令

| 文件 | 改动入口 |
| --- | --- |
| `app.tsx`、`assets/` | Guest 页面组合与资源 |
| `pocket.json` | Guest 项目构建配置、执行域 |
| `manifest.json` | Guest 发布身份与能力声明 |
| `pocket.editor.json` 或 `editor.json` | Studio 项目配置及模板记录 |
| `package.json`、`tsconfig.json` | 项目脚本、类型配置 |
| `AGENTS.md`、`CLAUDE.md` | 项目约定与 Agent 入口 |

项目目录运行 `npm run check` 做类型和框架约定检查，`npm run lint` 查具体规则，`npm run build` 生成 Guest 字节码与资源包，`npm run build:web` 生成浏览器产物。项目脚本引用 SDK 的绝对路径。移动 SDK 后需更新该引用。

从 SDK 目录同步旧项目的托管约定。托管块之外的项目规则会保留。

```sh
npm run sync:agents -- /absolute/path/to/existing-project
npm run check -- /absolute/path/to/existing-project
```

## 在 Studio 打开和调试

1. 从工具栏选择 **打开项目**，输入包含 `pocket.json` 的绝对目录。也可选择业务代码位于 `js/` 的 Flutter 项目根目录。外部路径创建与打开通过本机 loopback Studio 执行。
2. 打开后直接在原目录编辑、保存和构建。构建完成后在 Preview 操作实际页面，记录一次事件及可见结果。一张首帧截图只能说明首次渲染。
3. 从 SDK 目录运行 `npm run status` 检查服务，或访问 `http://127.0.0.1:8791/health`。生成项目可使用 `npm run editor:status`。端口由 Studio 服务管理器占用。若提示其他进程已使用端口，先确认进程归属。

完整 Flutter SDK 可通过 `npm --prefix sdk run init -- /absolute/path/to/my-app --template=app` 生成 Flutter 伴随宿主。独立 Web SDK 路径请按[安装与首个 App](Install-and-First-App.md)创建 JS/Preview 项目。Flutter 宿主接入见[宿主与硬件](Host-and-Hardware.md)。

`pocket.toolchain.json` 和 `pocket-lock.json` 由工具生成，分别记录 SDK、字节码 ABI、构建参数与依赖锁定信息。升级后通过上面的同步命令更新，保留在版本管理中。

## Studio 如何读取项目配置

Web SDK 0.1.49 优先读取项目根目录的 `pocket.editor.json`，找不到时读取 `editor.json`。两份文件不会合并。以下默认值用于 Studio 读取缺省字段，已有脚手架写入的值优先。

| 字段 | 取值与作用 |
| --- | --- |
| `id` | Studio 项目 ID，1–48 位，以小写字母开头，后续可用小写字母、数字和连字符。打开外部项目时可由 `pocket.json.name` 或目录名推导。 |
| `appId` | 小程序身份，优先取本字段，再取 `pocket.json.id`，缺省回退到 `pocket.host.demo`。1–128 位，字母或数字开头，后续还可使用点、下划线和连字符。不同应用应明确指定不同 ID。 |
| `name`、`title` | 项目名和显示标题，非空，最多各 160 个字符。打开项目优先使用 `pocket.json.title`，再取编辑器标题、名称等。 |
| `version`、`build` | 默认 `0.1.0` 和 `1`。版本以字母或数字开头，最多 64 位，还可使用 `._+-`。构建号是正整数。Studio 优先从编辑器配置读取这一组，两个都不存在时再取 `pocket.json`。成功构建才推进编号。 |
| `tickHz` | 默认 60，整数 1–120，单位 Hz。控制 Guest 逻辑更新频率，实际显示帧率受设备和负载影响。 |
| `entry`、`output`、`framework` | 分别默认 `app.tsx`、`app`、`solid`。对应的 `pocket.json.app` 字段优先。入口使用项目内相对路径，不能含 `..`。输出名以小写字母开头，可用小写字母和数字，段间用单个连字符。按本版编辑器 Schema 使用 `solid`。 |
| `template`、`conventions` | 模板默认 `app`，可选 `app`、`game`、`multi-app`。构建约定默认 `strict`，旧项目迁移可用 `warn` 只告警，`off` 关闭该项检查。 |
| `reusePublishedPackages` | 可选的已有发布包 ID 数组，不能重复或包含根应用自身。改名时这些外部包保持原 ID。 |
| `ecosystemModules` | 可选的生态模块 ID 数组，省略时读取 `pocket.json.surfaces.modules`。按项目需要选择已支持的模块。 |
| `previewHostConfig` | 默认关闭。设为 `true` 开启本机预览适配器发现，适用于支持文件属主和权限检查的 POSIX 环境。 |
| `cos`、`cloudflare` | 可选的云发布设置，省略时不启用对应的项目同步。参数见下表。 |

更改 `appId` 前先保存源码，再在 Studio 保存配置。编辑器会更新托管子应用、目录和精确匹配的应用引用。原生注册项、外部发布记录和旧 ID 的存储数据需要单独处理。嵌入式 Flutter 项目还要重新打包 System 资源。详见[项目身份与预览配置](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/EDITOR_PROJECT_CONFIGURATION.md)。

### 开发环境与本机预览

项目根目录的 `pocket.env.json` 可选。下面的示例让开发构建使用测试地址，发布构建使用正式地址。

```json
{
  "schemaVersion": 1,
  "profile": "dev",
  "publicPrefix": "POCKET_PUBLIC_",
  "variables": { "POCKET_PUBLIC_API": "https://dev.example.com" },
  "overrides": {
    "release": { "POCKET_PUBLIC_API": "https://api.example.com" }
  }
}
```

- 必填 `schemaVersion` 固定为 `1`，`variables` 是公开变量对象。变量名以大写字母开头，最多 64 位，只含大写字母、数字和下划线。值可为字符串、数值或布尔值。可选的 `publicPrefix` 非空，配置后所有变量名都要带此前缀。
- `profile` 默认 `dev`，还可选 `staging`、`release`。可选的 `overrides` 按这三个名称分组，同名值覆盖基础值。发布构建强制选用 `release`。可在构建元数据中核对 `envProfile`。请勿写入私钥或访问令牌。
- 开启 `previewHostConfig` 后，在 `<Studio 工作区>/preview-hosts/<id>.json` 设置 `projectId`、真实绝对路径 `projectRoot`、`hostConfig` 和 HTTP 白名单 `http.allowedOrigins`、`http.allowedRoutes`（每项写 `method` 和 `path`）。目录权限为 `0700`，文件为 `0600`。从本机回环地址访问，检查预览状态是否为 `ready`。此设置只影响本地预览。

### 发布目标与同步选项

| 配置位置 | 参数与生效方式 |
| --- | --- |
| `cos` | `enabled` 启用，`syncOnPublish` 控制发布时同步。`bucket` 和 `region` 指定存储桶与地域，`keyPrefix` 指定对象前缀，`publicBaseUrl` 是公开下载根地址。详见 [COS 发布](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/COS_PUBLISH.md)。 |
| `cloudflare` | `enabled` 启用，`syncOnPublish` 控制同步，`purgeCacheOnPublish` 控制发布时清缓存，`targets` 是目标数组。 |
| `cloudflare.targets[]` | 提供凭据配置名 `profileId`、存储桶 `bucket` 和公开根地址 `publicBaseUrl`。缺少配置名或桶名时 Studio 会跳过该项。可按需指定账户 `accountId`、对象前缀 `keyPrefix`、区域 `zoneId`、Pages 项目 `pagesProjectName` 和 Worker 脚本 `workerScriptName`。 |
| `cloudflare.targets[].platforms`、`role` | 平台数组默认 `["*"]`，可选 `ios`、`android`、`macos`、`windows`、`linux`、`web`、`wechat`。路由默认 `primary`，备用目标用 `fallback`。 |

云端发布桶用于分发构建产物。修改桶或对象前缀不会改变设备上的小程序存储配额。
