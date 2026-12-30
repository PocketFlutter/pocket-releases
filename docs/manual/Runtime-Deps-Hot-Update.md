# SDK 官方依赖热更与基线门禁配置（Layer 1–2）

从 **0.1.40** 起，移动端接入 `pocket-flutter-open-sdk` 后，支持仅对官方包注册表中的 **Layer 1（官方 JS/TS 依赖包字节码 `.qjbc`）** 与 **Layer 2（官方非代码资源包 `.pak`）** 进行透明热更新；**Layer 3（Dart AOT）** 与 **Layer 4（原生二进制 / 系统权限）** 保持随宿主发版不变。

**SDK 层热更与业务小程序更新完全解耦、独立配置**：宿主配好一次，旗下全部小程序（`PocketSystemHost` 中的 SystemUI、1P 内置、3P 下载、按需小程序，以及独立 `PocketApp` / `PocketView`）即可共享最新官方依赖修复与优化，无需业务方逐个重打包。

---

## 一、四层架构边界与双轨独立原则

| 层级 | 包含内容 | 是否支持热更 | 与业务更新的关系 |
| --- | --- | --- | --- |
| **Layer 1** | 官方 JS/TS 运行时与 UI 依赖（`@pocket/runtime-core`、`@pocket/ui`、`@pocket/skins`、`@pocket/router`、`@pocket/open-sdk`、`@pocket/arc`、`@pocket/liquid_glass`、`@pocket/looseleaf`、`@pocket/vn` 等）编译产物 `.qjbc` | **支持** | 独立仓库与签名索引，所有外置依赖的小程序同一 QuickJS Realm 共享 |
| **Layer 2** | 官方非代码资源包 `.pak`（`pkg:<slug>/...` 命名空间内的主题 tokens、图标、资源包） | **支持** | 原生 `merge_overlay_paks` 合并；键冲突时小程序自身 `app.pak` 永远优先生效 |
| **Layer 3** | Flutter/Dart 宿主代码（`pocket_flutter`、`pocket_updates`、`pocket_system`、`pocket_bridge`、`pocket_sdk` 与原生插件 Dart 侧） | 否 | 作为运行时兼容基线（`HostBaselineTrack`）锁定 |
| **Layer 4** | 原生 Rust/C/C++ 二进制（`libpocket_flutter.so`、`PocketFlutter.xcframework`）、FFI ABI 与系统权限清单 | 否 | 决定 `bytecodeAbi`、`bindingGeneration` 与原生能力集合 |

### 为什么 SDK 层更新要和业务更新分开配？

- **更新源与签名私钥分离**：
  - **业务更新**（`PocketAppConfig.updates` / `PocketUpdateSpec`）由业务方使用自己的 CDN、业务签名密钥与目录控制业务小程序（`app.qjbc` + `app.pak`）。
  - **SDK 层更新**（`PocketRuntimeDepCoordinator`）使用官方或平台镜像的注册表索引（默认 R2 主源 `https://registry.pocketflutter.com` + GitHub Pages 备源 `https://pocketflutter.github.io/pocket-releases`）与官方 Ed25519 公钥，落盘在宿主全局共享 `_blobs/<sha256>`，避免业务发版误覆盖公共运行时，也避免 SDK 修复需要所有业务重打包。
- **平台可通过覆盖参数统一灰度或回滚**：若需要对某个官方包做灰度固定或紧急回退，宿主无需改源，只需传入 `runtimeDepVersionOverrides` 或开启 `forceBaselineRuntimeDepsOnly: true`。

---

## 二、Flutter / `open-sdk` 宿主侧配置

仅需在宿主初始化阶段配置一次 `PocketRuntimeDepCoordinator`，并注入 `PocketSystemHost` 或 `PocketAppConfig` / `PocketView`：

```dart
import 'dart:async';
import 'dart:io';

import 'package:pocket_flutter/pocket_flutter.dart';
import 'package:pocket_sdk/pocket_sdk.dart';
import 'package:pocket_system/pocket_system.dart';
import 'package:pocket_updates/pocket_updates.dart';

// 1) 创建独立的 SDK 层依赖更新协调器（cacheDir 与业务更新目录分开）
final runtimeDeps = PocketRuntimeDepCoordinator(
  cacheDir: Directory('${appSupportDir.path}/pocket_runtime_deps'),
  // 默认指向官方双源与内置 Ed25519 公钥；私有镜像部署时按需覆盖：
  // r2Origin: 'https://your-r2-mirror.example.com',
  // githubOrigin: 'https://your-pages-mirror.example.com/pocket-releases',
  // publicKeyPem: yourCustomRegistryPublicKeyPem,
);

// 可选：将随宿主 App 资产打包的离线基线 .qjbc / .pak 注册为兜底
// await runtimeDeps.store.registerBaseline(
//   packageName: '@pocket/runtime-core',
//   version: kPocketHostSdkVersion,
//   bytecodeBytes: bundledCoreQjbcBytes,
//   hostCompatibility: const PocketHostCompatibility(
//     trackId: 'host-0.1.40-qjs12',
//     bytecodeAbi: kPocketHostBytecodeAbi,
//     bindingGeneration: 12,
//     minHostSdkVersion: kPocketHostSdkVersion,
//   ),
// );

// 2) 在后台按当前 Layer 3-4 基线静默拉取兼容的 Layer 1-2 更新（不阻塞首屏）
unawaited(
  runtimeDeps.syncForHostBaseline(
    const PocketHostBaselineIdentity(
      // 默认使用编译固化的 kPocketHostSdkVersion / kPocketHostBytecodeAbi / kPocketHostPackageVersions
      installedCapabilities: <String>{
        'platform.apps.open',
        'platform.storage.get',
        // ... 宿主实际挂载并开放的 capability
      },
    ),
  ),
);
```

随后把 `runtimeDeps` 注入到对应的宿主入口即可：

### A. 多小程序开放宿主（`PocketSystemHost`）

注入后，SystemUI、1P 内置小程序、3P 下载小程序与按需小程序全部自动继承共享热更解析与基线兜底：

```dart
PocketSystemHost(
  config: hostConfig,
  runtimeDepResolver: runtimeDeps,
  // 可选：显式指定宿主基线（不传时由宿主结合内置能力自动推导）
  // hostBaseline: customHostBaseline,
  // 可选：灰度或紧急锁版本（例如来自签名 platform-catalog 的版本覆盖）
  // runtimeDepVersionOverrides: const <String, String>{'@pocket/ui': '0.1.7'},
)
```

### B. 独立 App（`PocketAppConfig`）或单视图嵌入（`PocketView`）

业务小程序自身的更新继续配置在 `updates`，官方依赖热更配置在 `runtimeDepResolver`：

```dart
PocketAppConfig(
  appId: 'com.example.miniapp',
  updates: businessUpdateSpec, // 业务更新（独立）
  runtimeDepResolver: runtimeDeps, // SDK 层依赖热更（全局共享）
  // runtimeDepVersionOverrides: const <String, String>{'@pocket/ui': '0.1.7'},
  // forceBaselineRuntimeDepsOnly: false, // 设为 true 可一键强制回退基线
)
```

或直接用于 `PocketView`：

```dart
PocketView(
  packageSource: packageSource,
  runtimeDepResolver: runtimeDeps,
  hostBaseline: hostBaseline,
)
```

---

## 三、小程序构建侧配置（外置共享依赖）

在小程序项目的 `pocket.json` 中声明外置共享依赖模式：

```json
{
  "runtimeDeps": {
    "mode": "external"
  }
}
```

或在构建命令显式传参：

```sh
bun sdk/pocket.ts build-guest --project-root=/abs/path/to/miniapp --shared-sdk-deps=external
```

开启后：
1. 工具链将官方包（`solid-js`、`@pocketjs/framework`、`@pocket/*`）外置为读取 QuickJS Realm 内的单例注册表 `globalThis.__pocket_sdk__`，保证响应式信号、皮肤上下文与 Tailwind 样式表（`registerStyles(STYLE_IDS)` 先于业务入口执行）在共享依赖之间保持单一实例。
2. 构建产物在 `app.bytecode.json` 与 `guest-manifest.json` 中写入声明式依赖范围：
   - `"runtimeDependencies"`: Layer 1 共享字节码约束（如 `{"@pocket/runtime-core": "~0.1.40", "@pocket/ui": "~0.1.6"}`）
   - `"resourceDependencies"`: Layer 2 资源包约束
3. **向后兼容**：默认仍为 `inline`。未开启 `external` 的存量小程序继续走原有单文件 `app.qjbc` + `app.pak` 加载路径，与外置依赖小程序在同一宿主内可安全混跑。

---

## 四、严格按 Layer 3–4 基线约束的发布与防砖机制

1. **发布期静态检查与多轨道并存**
   - 任何 Layer 1–2 热更新发布时，工具链会运行兼容性检查（`check_runtime_dep_compat.ts`）：扫描源代码中引用的宿主能力与公开导出符号。
   - 若 Layer 1 包调用了老基线轨道尚未提供的宿主能力，或在同 `0.x` patch 轨道移除了公开导出符号，CI 将直接阻断；需要新原生能力的功能必须提升 `minHostSdkVersion` 并绑定到新的 `HostBaselineTrack`，不得下发给老宿主。
   - `registry_builder.ts` 在生成 `registry/v1/signed-index.json` 时保留历史 `hostBaselines[]` 与各轨道 `runtimeReleases[]`，确保新老版本手机端都能各自拉到自身基线匹配的最高兼容热更包。
2. **端侧 5 项准入校验 + 严格 `0.x` SemVer**
   - 客户端 `PocketRuntimeDepCoordinator` 在同步与解析阶段严格校验全部 5 项宿主不变量：`bytecodeAbi`、`bindingGeneration`、`minHostSdkVersion <= hostSdkVersion <= maxHostSdkVersion`、`requiredHostCapabilities ⊆ installedCapabilities`、`requiredHostPackages` 满足，并且遵循 `0.x` 不跨 `minor` 的 SemVer 约束。
3. **三级回退、自动隔离与防砖逃生舱**
   - **三级解析顺序**：已验签热更包（`_blobs/<sha256>`） → 本地上一可用版本 → 随 `open-sdk` 打包的离线基线。
   - **失败自动隔离（Quarantine）**：若某个热更版本的 `.qjbc` 或 `.pak` 在加载/求值阶段失败，`PocketView` 会自动调用 `reportFailure` 将该版本写入持久化的 `quarantine.json`，并立刻退回基线重载；`PocketSystemHost` 在 SystemUI 连续两次启动失败后自动启用 `forceBaselineOnly: true`，保障桌面/宿主永不因热更依赖变砖。

[部署与更新](Deployment-and-Updates.md) · [宿主与硬件](Host-and-Hardware.md)
