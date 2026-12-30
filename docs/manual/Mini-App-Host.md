# Pocket 小程序宿主配置

适用于 Pocket Flutter SDK **0.1.54**。小程序的目录、启动和跨应用策略由 JS SystemUI 管理。Flutter 宿主选定可信 SystemUI、注册可启动的应用，并批准原生能力与资源预算。三个配置入口各自对应一个边界。

| 配置入口 | 配置内容 |
| --- | --- |
| JS 工程的 `pocket.system.json` | 系统身份、内置应用目录、安装快照、展示样式和申请的内存预算 |
| Dart `PocketAppConfig` | 单应用的构建产物、签名更新、权限、原生插件、输入和资源上限 |
| Dart `PocketSystemHost` | 系统与子应用注册表、容器生命周期、原生导航、远程配置和平台 HTTP 传输 |

持久化键值存储、容量和第三方签名目录的配额配置见 [小程序存储](Mini-App-Storage.md)。

## `pocket.system.json` 定义系统和应用目录

将文件放在 JS 项目根目录，与 SystemUI 的 `pocket.json` 同级。每个目录项指向一个项目内的应用清单。下面的示例设置一个 SystemUI 和一个备注小程序。

```json
{
  "$schema": "https://pocketjs.dev/schema/pocket-system-1.json",
  "pocketSystem": 1,
  "id": "com.example.workspace.system",
  "name": "example-workspace",
  "title": "工作台",
  "version": "1.0.0",
  "roles": {
    "systemUI": "com.example.workspace"
  },
  "applications": {
    "installPolicy": { "model": "managed", "mutable": false },
    "backgroundExecution": "suspend",
    "presentation": { "style": "sheet" },
    "catalog": [
      {
        "package": "com.example.workspace",
        "manifest": "pocket.json",
        "required": true,
        "memory": { "heapLimitBytes": 134217728, "maxPakBytes": 8388608 }
      },
      {
        "package": "com.example.notes",
        "manifest": "apps/notes/pocket.json",
        "required": true,
        "presentation": { "title": "备注", "viewport": [390, 844], "style": "page" },
        "memoryPolicy": "UI_MINI",
        "memory": { "maxPakBytes": 8388608 }
      }
    ]
  },
  "installation": {
    "installedPackages": ["com.example.workspace", "com.example.notes"]
  }
}
```

| 字段 | 默认值和约束 |
| --- | --- |
| `$schema` | 系统项目格式要求填写的 Schema 地址。模板填写 `https://pocketjs.dev/schema/pocket-system-1.json`。 |
| `pocketSystem`、`id` | 必填。`pocketSystem` 固定为整数 `1`，`id` 是非空系统 ID。 |
| `name`、`title`、`version` | 系统项目必填的名称、标题和版本。名称使用小写连字符分段，版本使用语义版本格式。 |
| `roles.systemUI` | 必填，必须指向目录中已安装且 `required: true` 的包。 |
| `applications.installPolicy.model`、`mutable` | 系统项目要求 `model` 为 `managed`、`mutable` 为布尔值。SDK 模板用 `managed` 和 `false`，Studio 重命名系统项目要求这个组合。 |
| `applications.backgroundExecution` | 系统项目显式填写 `suspend`。JS runtime 省略时按 `suspend` 处理。显式写 `continue` 会被当前 SystemUI runtime 拒绝，隐藏应用不继续运行 guest tick。 |
| `applications.presentation.style` | 系统默认 `sheet`。可用 `page` 或 `sheet`，`push` 归一为 `page`，`modal` 和 `bottom-sheet` 归一为 `sheet`。 |
| `applications.catalog` | 必填数组。包 ID、清单路径和构建产物名称需各自唯一。 |
| `catalog[].package`、`manifest`、`required` | 都必填。`package` 与目标 `pocket.json` 的 `id` 一致。`manifest` 是指向真实文件的项目内相对路径。`required: true` 要求安装快照包含它。 |
| `catalog[].presentation` | 可省略。提供展示元数据时同时填写 `title`（1–128 字符）和 `viewport: [宽, 高]`（两个正整数），可用 `style` 覆盖默认展示样式。目录样式优先于对应应用清单的样式，单次打开也可传展示样式。Flutter 容器统一逻辑宽度由 `viewportReferenceWidth` 控制。 |
| `catalog[].memory`、`memoryPolicy` | 可省略。字段、单位和批准规则见下节。 |
| `installation.installedPackages` | 必填。每个 ID 必须出现在目录里，不可重复。可选包能留在目录中而不加入安装快照。 |

### 按字节配置 QuickJS 堆和 PAK 准入

| JSON / Dart 字段 | 有效范围（含端点） | 省略行为 |
| --- | --- | --- |
| `memory.heapLimitBytes` / `memoryLimits.heapLimitBytes` | 65,536 字节至 2,147,483,648 字节，即 64 KiB 至 2 GiB | 无显式限制时，原生使用 16 MiB 加实际 PAK 大小。宿主没有显式授权时，JS 或 guest 清单可显式申请的堆上限按 16 MiB 审核。 |
| `memory.maxPakBytes` / `memoryLimits.maxPakBytes` | 1 至 536,870,912 字节，即 1 字节至 512 MiB | 无显式宿主上限时，申请值最多 512 MiB。底层文件加载入口另有 256 MiB 上限。 |

两项均使用正整数，显式填 `0` 会报错。PAK 的不可变副本计入 QuickJS 堆。进程 RSS、Dart 堆、纹理和 GPU 内存有各自的资源边界。

`memoryPolicy` 是系统目录的可选兼容档位，只给 QuickJS 堆设置预算。

| 档位 | 堆 |
| --- | --- |
| `UI_MINI` | 128 MiB（134,217,728 字节） |
| `GAME_STANDARD` | 512 MiB（536,870,912 字节） |
| `VIDEO_GAME_PRO` | 1 GiB（1,073,741,824 字节） |
| `VIDEO_GAME_ULTRA` | 2 GiB（2,147,483,648 字节） |

同时填写档位和 `memory.heapLimitBytes` 时，两者须相同。`maxPakBytes` 可独立声明。目录和已验证 guest 清单只能申请比 Flutter `PocketAppConfig.memoryLimits` 相同或更小的值，省略项继承宿主值。guest 清单只接收明确的 `memory` 字节字段。超过可信宿主授权的申请在挂载前被拒绝。 [内存限制源码说明](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/APP_MEMORY_LIMITS.md)

### JS 策略控制跨应用操作和前后台行为

`installPocketSystem(manifest, options)` 来自 `@pocket/surfaces/system`，需要宿主桥 `bridge`。在可信 SystemUI 的 JS 初始化代码内设置以下选项。

| 字段 | 默认值和行为 |
| --- | --- |
| `policies[appId].allowedOpenApps` | 空列表。声明该应用可打开的目标 ID。 |
| `policies[appId].messageTargets` | 空列表。声明该应用可发送消息的目标 ID。 |
| `policies[appId].sharedNamespaces` | 空列表。共享命名空间使用字母或数字开头，只含字母、数字、点、下划线和连字符，最多 64 字符。 |
| `maxResidentApps` | `3`，有效范围为 `1..256` 的整数，包含不可驱逐的 SystemUI。适用于 JS 常驻管理，与 Flutter 原生硬上限 `maxInstances` 一起生效。 |
| `presets` | 可省略，继承系统默认值。可提供 `darkMode` / `colorScheme`、`accentColor` / `accent`、`density`、展示样式或 `skin` / `uiSkin`。 |
| `openMode`、`externalOpen` | 可省略，默认嵌入当前容器。根 SystemUI 设为 `fullscreen` 时须提供 `externalOpen`，由 Flutter 打开独立路由。子应用发起的打开留在当前容器。 |

开放平台的 SystemUI 还可按部署需要配置 `platformEnv`、`platformChannel`、`platformCatalog`、`launchPermits` / `requestLaunchPermit`、`runtimeIdentity`、`runtimeConsent`、`runtimeRevocations` 和 `controlPlane`。这些接入选项可省略，环境与渠道默认沿用宿主；端点和后台配置见 [平台能力与认证](Platform-Capabilities.md)。

策略来源应用和目标应用都须存在于目录中。同一策略列表内不能重复。示例把备注应用的共享命名空间设为 `workspace`，并仅允许它向 SystemUI 发送消息。

```ts
import { installPocketSystem, type PocketSystemV1 } from "@pocket/surfaces/system";
import type { HostBridge } from "@pocket/ui/host";

export function installWorkspace(manifest: PocketSystemV1, bridge: HostBridge) {
  return installPocketSystem(manifest, {
    bridge,
    maxResidentApps: 3,
    policies: {
      "com.example.notes": {
        allowedOpenApps: [],
        messageTargets: ["com.example.workspace"],
        sharedNamespaces: ["workspace"],
      },
    },
  });
}
```

## `PocketAppConfig` 设置每个应用的可信宿主策略

从 `package:pocket_sdk/pocket_sdk.dart` 导入 `PocketAppConfig`。`PocketGuestSecurityPolicy` 由 `package:pocket_flutter/pocket_flutter.dart` 导出，签名更新的 `PocketUpdateConfig` 由 `package:pocket_updates/pocket_updates.dart` 导出。SystemUI 与每个子应用各有独立配置。使用 `PocketBundledApplicationCatalog.applicationsWithNativePolicies` 时，目录保留应用 ID 与产物，`nativePolicies` 提供按 ID 批准的原生策略。每个键必须和配置的 `appId` 完全匹配，并且对应目录中的可启动应用。

| 字段 | 默认值 | 用法和边界 |
| --- | --- | --- |
| `appId` | 必填 | 与构建清单、JS 目录和 Flutter 注册键对应。长 1–128 字符，由字母或数字开头，其余可用字母、数字、点、下划线和连字符。 |
| `bytecodeAsset` | `assets/app.qjbc` | Flutter bundle 内的 QuickJS 字节码。 |
| `pakAsset` | `assets/app.pak` | Flutter bundle 内的 PAK。 |
| `metadataAsset` | `assets/app.bytecode.json` | 构建元数据，包含运行时 ABI 等信息。 |
| `manifestAsset` | `assets/guest-manifest.json` | guest 清单，含能力声明等信息。 |
| `bootstrapMetadataJson`、`bootstrapManifestJson` | `null` | 已验证的内联启动 JSON，提供时对应步骤直接使用这些内容。 |
| `updates`、`downloadOnOpen` | `null`、`false` | 设置签名更新源。启用下载启动要求完整的更新配置，执行产物来自已验证的更新包。 |
| `showFps` | `false` | 应用的帧率显示。 |
| `fontFamilyFallback` | 空列表 | Pocket 字体槽之后尝试的 Flutter 字体族。 |
| `keyboardInputEnabled`、`keyboardAutofocus` | 均为 `false` | 启用真实 Flutter 键盘按键源，以及是否自动请求焦点。 |
| `rawTextInputEnabled` | `false` | 允许 guest 请求原始键盘与 IME 会话（`textInput.rawOpen`）。 |
| `textLayoutCacheCapacity` | `256` | 原生文本布局缓存的条目数，必须大于 0。 |
| `keyboardButtonMap` | 空映射 | `LogicalKeyboardKey` 到 PocketJS `BTN` 位值的覆盖表。未列出的按键沿用默认映射。 |
| `allowedPermissions` | 空集合 | 插件可使用的宿主权限名。系统权限仍在实际需要时按平台规则处理。 |
| `pluginFactories` | 空列表 | 每个已验证的 guest generation 新建插件提供者。 |
| `defaultPluginFactories` | 空列表 | 后备插件。在显式插件已占用相同 ID 或能力时跳过，并受能力上限约束。 |
| `additionalCapabilities` | 空集合 | 宿主附加到会话的已支持能力。提供者和能力声明仍应正确配置。 |
| `capabilityCeiling` | `null` | 宿主允许的会话能力上限。`null` 表示没有这层额外过滤，空集合将限制受此字段过滤的能力。 |
| `recordingFactory`、`diagnostics` | 均为 `null` | 每代运行时的有界调试录制工厂和诊断接收方。跨 Flutter 重建保留稳定工厂。会话录制仅在非 Release 且未启用 App Store 捆绑模式时开放。 |
| `compositorSurfaces` | 空映射 | 可信应用 ID 到 compositor 句柄的表。业务应用句柄为整型 `2..63`，避免碰撞。在容器中只允许可信 SystemUI 提供，键必须在子应用注册表内。 |
| `workerHttpOrigins` | 空集合 | 可信 Worker HTTP 节点的精确 HTTP(S) origin，例如 `https://api.example.com`。启用它要求相应的 Worker HTTP 声明和宿主审批。 |
| `disallowWorker` | `false` | 为 `true` 时阻止加载 native Worker，并过滤 `runtime.worker` 和 `net.http`。`remote` 工厂默认为 `true`。 |
| `offloadProviderFactory` | `null` | 为每代运行时提供并负责关闭 `io.offload` 提供者。网络访问由提供者自己的宿主策略控制。 |
| `memoryLimits` | `PocketMemoryLimits()` | QuickJS 堆与 PAK 可信上限。两项默认为 `null`，见上节。 |
| `guestSecurity` | `PocketGuestSecurityPolicy()` | `hardenBuiltins: false`，`maxNodes: null`，`maxDrawOps: null`。启用 `hardenBuiltins` 强化 UI realm 内置对象。节点与绘制操作上限均为 `1..1000000` 的整数，省略时不加此覆盖。realm 创建后固定。 |
| `runtimeDepResolver`、`hostBaseline` | 均为 `null` | Layer 1–2 运行时依赖解析器和用于筛选兼容依赖的 Layer 3–4 宿主基线身份。 |
| `runtimeDepVersionOverrides` | `null` | 运行时依赖包 ID 到版本的覆盖映射。 |
| `forceBaselineRuntimeDepsOnly` | `false` | 设为 `true` 后仅解析宿主捆绑的基线依赖。 |

[小程序项目](Mini-App-Project.md)在 `pocket.json` 中用 `engine.capabilities.requires` 和 `engine.capabilities.enhances` 声明引擎要求。Guest 的 `manifest.json` 和生成的 `guest-manifest.json` 用 `capabilities.requires` 和 `capabilities.optional` 声明必需和可选能力。Flutter 必须提供或批准对应能力，插件权限另受 `allowedPermissions` 约束。跨小程序打开、消息与命名空间使用上节的 JS 策略审批。 [Flutter API](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/FLUTTER_API.md)

### `updates` 配置签名包下载

`PocketUpdateConfig` 实现 `PocketUpdateSpec`。可用 `PocketAppConfig(updates: ..., downloadOnOpen: true)` 配合本地启动元数据，也可由可信宿主调用 `PocketAppConfig.remote`。后者要求 `appId`、`updates`、`runtimeAbi`、`minBuild`，自动提供内联元数据和清单、开启 `downloadOnOpen`，其余可传 `capabilityCeiling`、`guestSecurity`、`disallowWorker` 和 `memoryLimits`。

| `PocketUpdateConfig` 字段 | 默认值和约束 |
| --- | --- |
| `url` | 空字符串。指向直接更新清单，和 index / 结构化端点二选一。 |
| `indexUrl` | 空字符串。包索引路径必须以 `/latest.json` 结尾，URL 不含用户信息、查询串或片段。 |
| `baseUrl`、`hostVersion`、`packageVersion` | 均为空字符串，结构化端点须同时设置三项。版本是 1–128 字符的安全路径段，由字母或数字开头，其余可含点、下划线和连字符。未提供 `indexUrl` 时推导 `<baseUrl>/pocket/<hostVersion>/<appId>/latest.json`。 |
| `keyId`、`publicKey` | 均为空字符串。直接信任公钥模式要同时填写两项。 |
| `trustRootKeyId`、`trustRootPublicKey`、`trustPolicyUrl` | 均为 `null`。根信任策略模式要同时配置三项。 |
| `namespace` | `default`。包缓存命名空间只允许字母、数字、下划线和连字符。 |
| `fallbackUrls` | 空列表。主源不可达或超时，可按序尝试镜像，镜像仍要验证。 |
| `debugHttpHosts` | 空列表。按主机名特许调试 HTTP，部署默认使用 HTTPS。 |

`PocketLaunchPolicy` 可选 `cacheOnly`（只用本地或缓存）、`cacheFirst`（已验证缓存可立即用，后台检查）、`networkFirst`（配置了更新源时先检查并下载）。只有远程包且无可用已验证缓存的首次打开时，实际执行要等待签名包到位。`POCKET_APP_STORE=true` 的 Flutter 捆绑分发配置关闭远程加载。 [部署与更新](Deployment-and-Updates.md)

## `PocketSystemHost` 设置 Flutter 容器

从 `package:pocket_system/pocket_system.dart` 导入宿主和容器相关类型。

| 字段 | 默认值 | 用法和边界 |
| --- | --- | --- |
| `key` | `null` | Flutter widget identity。需更换固定信任配置时，新建 host mount。 |
| `systemUI`、`applications` | 必填 | 可信 SystemUI 配置和子应用 ID 到 `PocketAppConfig` 的映射。 |
| `maxInstances` | `8` | 原生同时存活会话的硬上限，至少 1，包含 SystemUI。达到上限时不会由 Dart 自动淘汰实例。 |
| `controller` | `null` | `PocketSystemHostController` 暴露实例快照和 `requestBack()`、`requestLaunchApp(request)`。传入的 controller 由创建者释放。 |
| `recordings`、`diagnostics` | 均为 `null` | 宿主级调试录制库与持久诊断。省略诊断时，宿主创建默认 app-support 收集器。 |
| `catalogLoader` | `null` | 自定义匹配已验证 SystemUI 根包哈希的目录加载器。匹配后在宿主边界更新子应用注册表。 |
| `openPlatform` | `null` | 可选 `PocketOpenPlatformHostConfig`，见下节。跨重建保留相同配置。 |
| `platformTrust`、`platformCatalogStore` | 均为 `null` | 第三方目录和许可信任策略提供者、单调目录与撤销的持久化存储。未传存储时默认使用 app-support。 |
| `platformCatalogBaseUrlAllowHttp` | `false` | 第三方目录中的包地址是否允许 `http://`。 |
| `platformEnv`、`platformChannel` | `prod`、`stable` | 第三方目录与启动许可的固定环境和渠道，必须非空，不能有首尾空白、斜杠、反斜杠或 NUL。 |
| `onClose`、`onCloseWithResult` | 均为 `null` | 接收容器请求关闭和结构化关闭结果。结果可为 `null`，也可包含 `appId`、`cancelled`、`value` 和 `reason`。 |
| `initialLaunch` | `null` | 首帧前的一次性 `PocketSystemLaunchRequest`。挂载后主动打开用 controller。 |
| `active` | `true` | 与 Flutter 祖先的 `TickerMode` 联合控制。任一禁用会暂停容器的 SystemUI 与子应用，并停止拦截 Back。 |
| `cacheFirst` | `false` | 优先显示健康且已验证的 SystemUI 缓存，后台检查更新。缓存缺失时等待下载。 |
| `backgroundColor` | `Color(0xFF000000)` | SystemUI 根界面、启动和错误背景色。子合成层透明。 |
| `viewportReferenceWidth` | `null` | 大于 0 且有限的逻辑像素宽度。省略时用宿主视口。指定后根高度按宿主宽高比推导，子合成层继承缩放。 |
| `nativeEdgeExitEnabled` | `true` | 允许未被处理的原生边缘返回手势退出容器。禁用时 JS 仍可处理返回手势。 |
| `nativeExitRoute` | `null` | 在嵌套 Navigator 场景中显式指定外层 `TransitionRoute<dynamic>`。 |
| `enableDefaultAudio` | `true` | 允许 SDK 加装后备音频插件，受显式插件和能力上限约束。 |
| `runtimeDepResolver`、`hostBaseline`、`runtimeDepVersionOverrides` | 均为 `null` | 跨 SystemUI 和子应用共享的运行时依赖解析器、基线身份和版本覆盖。 |
| `platformUpdateRequestTimeoutForTesting`、`platformClockForTesting` | 均为 `null` | 测试专用的超时和时钟注入。 |

`initialLaunch` 请求必须有非空子应用 ID，且最终由可信注册表批准，不能指向 SystemUI。没有 `catalogLoader` 时，构造阶段会检查该 ID 是否已在子应用表中。可选的 `arguments` 必须可编码为 JSON，UTF-8 编码最多 65,536 字节。`presentationStyle` 可省略，也可传 `page` 或 `sheet` 等规范化前的样式。`closeContainerWhenEmpty` 默认 `true`。

`systemUI`、`applications`、`maxInstances` 以及 `recordings`、`diagnostics`、`openPlatform` 等固定配置应在挂载期间保持稳定。`active` 可随 Flutter 标签页可见性更新。

### 从内置包或一个已验证的宿主描述加载

- Flutter 已有 `MaterialApp` 或 Navigator 时直接嵌入 `PocketSystemHost`。若 Pocket 管理顶层启动，可用 `PocketSystemHostApplication` 和 `fromBundledAssets`。内置目录需要 `catalogAsset`、`assetPrefix`、`firstCompositorHandle`、`lastCompositorHandle` 和 `systemUI`。可选 `reservedAppIds`、`nativePolicies`、`keyboardInputAppIdPrefixes` 默认为空，`bundle` 默认使用 `rootBundle`。
- 已预先加载可信 `PocketHostConfig` 时，可用 `PocketSystemHost.fromHostConfig(config: config)`。实例字段由描述生成，可通过 `approveSystemUI(config)` 和 `approveApplication(appId, config)` 附加宿主批准的策略。未提供回调时使用已加载配置。可选 `reloadHostConfig(rootPayloadSha256)` 提供定制加载，同一根哈希可复用已验证的描述。
- Flutter 路由和系统退出接收原生回调，小程序内部页面跳转、栈和结果仍由 SystemUI 管理。嵌入和全屏是 Flutter 容器选择，`page` 和 `sheet` 是容器内的小程序展示选择。 [Flutter 混合宿主 API](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/HYBRID_HOST_API.md)

`PocketSystemHostApplication` 还支持以下启动选项，省略时为 `null`，布尔值另行注明。

| 配置 | 作用 |
| --- | --- |
| `loadBundledApplications`、`buildSystemUI`、`buildApplications` | 原始构造函数必填，分别读取目录、由目录构造根应用和子应用。 |
| `loadHostConfig`、`hostConfigUrl` | 自定义宿主配置加载器或宿主配置 URL，用于远程或调试启动。 |
| `initialHostConfig`、`initialHostConfigError`、`initialBundledApplications`、`initialCatalogError` | 可在挂载前提供已经完成的宿主描述或内置目录加载结果。 |
| `appBuilder`、`onStartupError`、`onExit` | 自定义 Flutter 包装界面、接收启动失败、处理容器退出。 |
| `showPerformanceOverlay` | 默认 `false`，控制 Flutter 性能浮层。 |

如需兼容热更新，可为 `hostBaseline` 提供 `PocketHostBaselineIdentity`。其 `hostSdkVersion`、`bytecodeAbi`、`installedHostPackages` 默认采用 SDK 内建的版本、ABI 和已安装宿主包清单。`bindingGeneration` 默认 `12`，`installedCapabilities` 默认空集合。填入的内容应与实际 Flutter 宿主相符。 [运行时依赖热更新](Runtime-Deps-Hot-Update.md)

### 开放平台 HTTP 传输独立配置

`PocketOpenPlatformHostConfig` 装配原生 `platform.open.request` 传输。它与签名包更新源、Worker origin 白名单各自独立。SystemUI 使用宿主批准的认证回调，子应用使用与自身 ID 绑定的会话凭证。

| 字段 | 默认值和边界 |
| --- | --- |
| `baseUrl` | 必填 `Uri`，默认要求 HTTPS。必须有主机名，不接受用户信息、查询串、片段或带穿越的路径段。 |
| `allowInsecureLoopbackHttp` | `false`。只用于明确启用的 loopback HTTP。 |
| `capability` | `platform.open.request`。自定义值必须是有效能力名。 |
| `getUserToken`、`getAppSessionToken` | 均为 `null`。前者用于可信 SystemUI，后者负责按 app ID 提供子应用的会话凭证。 |
| `getDeveloperToken`、`allowDeveloperAuth` | `null`、`false`。可信 SystemUI 开发者认证。 |
| `getMcpToken`、`getMcpAudience`、`allowMcpAuth` | `null`、`null`、`false`。可信 SystemUI 的 MCP 认证与默认 audience。 |
| `inspectOSPermission` | `null`。可选宿主侧 OS 权限检查。 |
| `httpClient` | `null`。省略时由提供者管理 HTTP 客户端。 |
| `timeout` | 15 秒，须大于 0。 |
| `maxRequestBodyBytes` | 262,144 字节（256 KiB），须大于 0。 |
| `maxResponseBodyBytes` | 229,376 字节（224 KiB），须大于 0。响应还要满足插件桥协议预算。 |
| `maxCachedAppSessions` | 64 个应用会话，有效范围 `1..1024`。 |

设置 `openPlatform` 后宿主已经为匹配的应用装配插件。避免在 `pluginFactories` 重复添加相同传输。 [平台能力与认证](Platform-Capabilities.md)

## Flutter 完整示例

对应前面的系统清单。宿主需要直接依赖 `pocket_sdk`、`pocket_system` 和 `pocket_flutter`。在[安装示例](Install-and-First-App.md)的同一 Git 仓库和 `sdk-v0.1.54` 引用下，后两者的路径分别为 `sdk/packages/pocket_system` 和 `sdk/packages/pocket_flutter`。构建两套 guest 产物后，把两个目录加入宿主 `pubspec.yaml` 的 `flutter.assets`。实际文件路径和构建产物名称要与下面的 Dart 配置对应。

```yaml
flutter:
  assets:
    - assets/system-ui/
    - assets/notes/
```

```dart
import 'package:flutter/material.dart';
import 'package:pocket_flutter/pocket_flutter.dart' show PocketGuestSecurityPolicy;
import 'package:pocket_sdk/pocket_sdk.dart';
import 'package:pocket_system/pocket_system.dart';

const systemUI = PocketAppConfig(
  appId: 'com.example.workspace',
  bytecodeAsset: 'assets/system-ui/app.qjbc',
  pakAsset: 'assets/system-ui/app.pak',
  metadataAsset: 'assets/system-ui/app.bytecode.json',
  manifestAsset: 'assets/system-ui/guest-manifest.json',
  compositorSurfaces: {'com.example.notes': 2},
  memoryLimits: PocketMemoryLimits(
    heapLimitBytes: 128 * 1024 * 1024,
    maxPakBytes: 8 * 1024 * 1024,
  ),
);

const notes = PocketAppConfig(
  appId: 'com.example.notes',
  bytecodeAsset: 'assets/notes/app.qjbc',
  pakAsset: 'assets/notes/app.pak',
  metadataAsset: 'assets/notes/app.bytecode.json',
  manifestAsset: 'assets/notes/guest-manifest.json',
  memoryLimits: PocketMemoryLimits(
    heapLimitBytes: 128 * 1024 * 1024,
    maxPakBytes: 8 * 1024 * 1024,
  ),
  guestSecurity: PocketGuestSecurityPolicy(
    hardenBuiltins: true,
    maxNodes: 20000,
    maxDrawOps: 40000,
  ),
  disallowWorker: true,
);

void main() {
  runApp(
    const MaterialApp(
      home: PocketSystemHost(
        systemUI: systemUI,
        applications: {'com.example.notes': notes},
        maxInstances: 4,
        viewportReferenceWidth: 390,
        initialLaunch: PocketSystemLaunchRequest(
          appId: 'com.example.notes',
          arguments: {'source': 'flutter'},
          presentationStyle: 'page',
          closeContainerWhenEmpty: false,
        ),
      ),
    ),
  );
}
```
