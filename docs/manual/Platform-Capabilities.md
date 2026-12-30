# Pocket 宿主平台能力接入与使用指南

本文面向**宿主集成开发者（Flutter）**与**业务页面开发者（JS/TSX）**，集中说明屏幕旋转、系统栏显隐与配色、屏幕常亮/亮度、外部链接跳转、设备信息与防截屏保护的接入流程、权限边界、实战示例与多实例恢复机制。

> 相关 Wiki：[宿主与硬件](Host-and-Hardware.md) · [能力与平台索引](Capabilities.md) · [API 与排障](API-and-Troubleshooting.md)<br>
> SDK 仓库详细参考：`sdk/docs/PLATFORM_EXPERIENCE.md` · `sdk/docs/DEVICE_INFO_PLUGIN.md` · `sdk/docs/SCREEN_PROTECTION_PLUGIN.md` · `sdk/docs/OPTIONAL_PLUGINS.md` · `sdk/docs/JS_API.md` · `sdk/docs/FLUTTER_API.md`

---

## 一、能力总览与分包结构

| 能力域 | Flutter 包与插件类 | JS 入口 | Capability 列表 | 所需权限 (`allowedPermissions`) | 多实例 / 生命周期恢复 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **屏幕旋转** | `pocket_platform` / `PocketPlatformPlugin` | `@pocket/ui/platform-experience` | `platform.orientation.set` | 无（前台生效） | 有序 Owner 栈，退出恢复 `defaultOrientations` |
| **状态栏/导航栏显隐** | `pocket_platform` / `PocketPlatformPlugin` | `@pocket/ui/platform-experience` | `platform.systemUi.setMode` | 无（前台生效） | 有序 Owner 栈，退出恢复 `defaultSystemUiMode` |
| **状态栏/导航栏配色** | `pocket_platform` / `PocketPlatformPlugin` | `@pocket/ui/platform-experience` | `platform.systemUi.set` | 无（前台生效） | 有序 Owner 栈，退出恢复宿主原始样式 |
| **屏幕常亮（防熄屏）** | `pocket_platform` / `PocketPlatformPlugin` | `@pocket/ui/platform-experience` | `platform.screen.setKeepAwake` | 无（前台生效） | 多实例引用聚合，全释放后关闭 |
| **应用内屏幕亮度** | `pocket_platform` / `PocketPlatformPlugin` | `@pocket/ui/platform-experience` | `platform.screen.getBrightness`、`platform.screen.setBrightness` | 无（前台生效） | 有序 Owner 栈，退出重置为系统亮度 |
| **触觉反馈** | `pocket_platform` / `PocketPlatformPlugin` | `@pocket/ui/platform-experience` | `platform.haptics.perform` | 无（80ms 节流） | 无持久状态 |
| **外部链接跳转（Opt-in）** | `pocket_platform` / `PocketExternalLinkPlugin` | `@pocket/ui/platform-experience` | `platform.externalLinks.canOpen`、`platform.externalLinks.open` | 无（宿主白名单限制） | 前台策略校验，拒绝危险 Scheme |
| **设备信息（独立可选包）** | `pocket_device_info` / `PocketDeviceInfoPlugin` | `@pocket/devtools_ui/device-info` | `deviceInfo.get` | `deviceInfo.read` | 只读快照，屏蔽硬件唯一 ID |
| **防截屏/隐私遮罩（独立可选包）** | `pocket_screen_protection` / `PocketScreenProtectionPlugin` | `@pocket/devtools_ui/screen-protection` | `screenProtection.setPreventScreenshot`、`screenProtection.setPrivacyOverlay`、`screenProtection.isRecording`、`screenProtection.events` | `screenProtection.control`、`screenProtection.observe` | 前台自动释放，多实例引用聚合 / Owner 栈 |

> 提示：`pocket_sdk` 核心包保持零三方依赖，以上插件均通过**按需添加依赖 + 显式注册 `pluginFactories`** 接入。

---

## 二、宿主端接入指南（Flutter）

### 1. 添加依赖（`pubspec.yaml`）

按业务需要引入对应可选包：

```yaml
dependencies:
  pocket_sdk:
    path: ../sdk
  pocket_platform:
    path: ../sdk/packages/pocket_platform
  pocket_device_info:
    path: ../sdk/packages/pocket_device_info
  pocket_screen_protection:
    path: ../sdk/packages/pocket_screen_protection
```

### 2. 注册插件与宿主恢复基线（`main.dart`）

```dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pocket_device_info/pocket_device_info.dart';
import 'package:pocket_platform/pocket_platform.dart';
import 'package:pocket_screen_protection/pocket_screen_protection.dart';
import 'package:pocket_sdk/pocket_sdk.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    PocketApp(
      viewportReferenceWidth: 375,
      config: PocketAppConfig(
        appId: 'com.example.pocketapp',
        // 仅授予业务实际需要的敏感权限
        allowedPermissions: const {
          'deviceInfo.read',
          'screenProtection.control',
          'screenProtection.observe',
        },
        pluginFactories: [
          (_) => PocketPlatformPlugin(
            // 子业务退出横屏或重置方向时恢复为竖屏
            defaultOrientations: const [DeviceOrientation.portraitUp],
            // 退出沉浸式全屏时恢复边缘到边缘模式
            defaultSystemUiMode: SystemUiMode.edgeToEdge,
          ),
          // 外部跳转按需注册，建议收敛 allowedSchemes / allowedHosts
          (_) => PocketExternalLinkPlugin(
            allowedSchemes: const ['https'],
            // allowedHosts: const ['docs.example.com'],
          ),
          // 设备信息：如需进一步脱敏，可设 includeMachineIdentifier: false
          (_) => PocketDeviceInfoPlugin(includeMachineIdentifier: true),
          // 防截屏/录屏保护
          (_) => PocketScreenProtectionPlugin(),
        ],
      ),
    ),
  );
}
```

### 3. iOS / Android 原生配置核对清单

1. **屏幕旋转**：
   - **iOS (`ios/Runner/Info.plist`)**：确保 `UISupportedInterfaceOrientations`（及 `~ipad`）包含所有允许旋转的方向（如 `UIInterfaceOrientationPortrait`、`UIInterfaceOrientationLandscapeLeft`、`UIInterfaceOrientationLandscapeRight`），否则系统层会拦截横屏请求。
   - **Android (`android/app/src/main/AndroidManifest.xml`)**：确保 `<activity>` 包含 `android:configChanges="orientation|keyboardHidden|keyboard|screenSize|smallestScreenSize|..."`，避免旋转重建 Activity。
2. **外部跳转 `canOpen` 检查**：
   - **iOS (`Info.plist`)**：如果业务需查询非 `http`/`https` 的自定义 Scheme（如 `weixin://`），必须在 `LSApplicationQueriesSchemes` 中声明。
   - **Android 11+ (`AndroidManifest.xml`)**：如果需要 `canOpen` 精确探测第三方 App，需在 `<queries>` 中声明目标 Scheme 或包名。

---

## 三、Guest 端清单声明（`manifest.json`）

Guest 必须在 `manifest.json` 中显式声明用到的能力（推荐放 `optional`，便于在桌面/Web 预览时优雅降级）及对应权限：

```json
{
  "protocolVersion": 1,
  "capabilities": {
    "requires": ["text.layout.native"],
    "optional": [
      "platform.systemUi.set",
      "platform.systemUi.setMode",
      "platform.orientation.set",
      "platform.screen.setKeepAwake",
      "platform.screen.getBrightness",
      "platform.screen.setBrightness",
      "platform.haptics.perform",
      "platform.externalLinks.canOpen",
      "platform.externalLinks.open",
      "deviceInfo.get",
      "screenProtection.setPreventScreenshot",
      "screenProtection.setPrivacyOverlay",
      "screenProtection.isRecording",
      "screenProtection.events"
    ]
  },
  "permissions": {
    "optional": [
      "deviceInfo.read",
      "screenProtection.control",
      "screenProtection.observe"
    ]
  }
}
```

---

## 四、业务 JS / TSX 使用示例

### 1. 屏幕旋转 + 响应横竖屏布局

```tsx
import { createEffect } from "solid-js";
import { createDisplayGeometry } from "@pocket/ui/display";
import { createPlatformExperience, isUnsupportedPlatformError } from "@pocket/ui/platform-experience";
import { usePocketRouteLifecycle } from "@pocket/router";

export function VideoPlayerPage(props: { host: HostBridge }) {
  const experience = createPlatformExperience(props.host);
  const geometry = createDisplayGeometry();

  // 实时根据宿主推送的新视口尺寸判断横竖屏（无需轮询）
  const isLandscape = () => geometry().width > geometry().height;

  // 进入播放页自动横屏 + 隐藏系统栏 + 屏幕常亮；离开页面自动还原
  usePocketRouteLifecycle({
    onEnter: () => {
      void experience.orientation.lock("landscape").catch(ignoreUnsupported);
      void experience.systemUi.hideBars("immersiveSticky").catch(ignoreUnsupported);
      void experience.screen.setKeepAwake(true).catch(ignoreUnsupported);
    },
    onLeave: () => {
      void experience.orientation.reset().catch(ignoreUnsupported);
      void experience.systemUi.resetMode().catch(ignoreUnsupported);
      void experience.screen.resetKeepAwake().catch(ignoreUnsupported);
    },
  });

  createEffect(() => {
    const g = geometry();
    console.log("Viewport:", g.width, g.height, "safeArea:", g.safeArea);
  });

  return <View>{/* 根据 isLandscape() 与 geometry().safeArea 排布播放器 */}</View>;
}

function ignoreUnsupported(error: unknown) {
  if (!isUnsupportedPlatformError(error)) {
    console.warn("Platform call failed:", error);
  }
}
```

常用方向控制方法：
- `experience.orientation.lock("portrait" | "landscape" | "all" | "portraitUp" | "landscapeLeft" | ...)`
- `experience.orientation.set(["landscapeLeft", "landscapeRight"])`：指定允许的方向集合
- `experience.orientation.unlock()`：传入 `[]` 解锁为跟随系统自由旋转
- `experience.orientation.reset()`：释放当前实例占领，还原为宿主 `defaultOrientations`

### 2. 状态栏 / 导航栏配色与显隐

```ts
// 1) 修改颜色与图标明暗（注意：@pocket/router 的 createPocketSystemUiSync 会自动同步皮肤配色）
await experience.systemUi.set({
  statusBarColor: 0x00000000, // 透明 ARGB
  statusBarIconBrightness: "light", // Android 浅色图标
  statusBarBrightness: "dark", // iOS 深色背景对应浅色文字
  systemNavigationBarColor: 0xff09090b,
  systemNavigationBarIconBrightness: "light",
});

// 2) 全屏隐藏系统栏（与配色互不覆盖）
await experience.systemUi.hideBars("immersiveSticky"); // 默认 immersiveSticky，支持 immersive / leanBack / manual
await experience.systemUi.setMode({ mode: "manual", overlays: ["top"] }); // 仅保留顶部状态栏
await experience.systemUi.showBars(); // 等价于 { mode: "edgeToEdge" }
await experience.systemUi.resetMode(); // 释放并还原宿主默认模式
```

### 3. 屏幕常亮与亮度控制

```ts
// 亮屏展示二维码：防熄屏 + 调高亮度
await experience.screen.setKeepAwake(true);
const { brightness } = await experience.screen.getBrightness<{ brightness: number }>();
await experience.screen.setBrightness(0.95);

// 离开页面时释放（多实例下若仍有其他前台页面持有常亮，屏幕会保持亮起）
await experience.screen.resetBrightness();
await experience.screen.resetKeepAwake();
```

### 4. 外部链接跳转

```ts
const url = "https://pocketjs.dev/docs";
const check = await experience.externalLinks.canOpen<{
  canOpen: boolean;
  reason?: string;
}>(url);

if (check.canOpen) {
  await experience.externalLinks.open(url);
} else {
  console.warn("无法打开外部链接:", check.reason);
}
```

### 5. 设备信息读取

```ts
import { createPocketDeviceInfoClient } from "@pocket/devtools_ui/device-info";

const deviceInfo = createPocketDeviceInfoClient(host);
const info = await deviceInfo.get();
// info: { provider, platform, osVersion, sdkInt, brand, manufacturer, model, machine, isPhysicalDevice }
```

### 6. 防截屏 / 录屏与隐私遮罩

```ts
import { createPocketScreenProtectionClient } from "@pocket/devtools_ui/screen-protection";

const guard = createPocketScreenProtectionClient(host);

// 1) 开启防截屏/录屏（Android FLAG_SECURE；iOS 安全遮挡）
await guard.setPreventScreenshot(true);

// 2) 配置切后台任务切换器隐私遮罩
await guard.setPrivacyOverlay({ mode: "blur" }); // 支持 "off" | "blur" | "color" | "secure"
// 若使用纯色遮罩：await guard.setPrivacyOverlay({ mode: "color", color: 0xff000000 });

// 3) 查询当前录屏状态（iOS 实时返回；Android 返回 false）
const recording = await guard.isRecording();

// 4) 订阅截屏与录屏状态变化事件（iOS 有效）
const sub = guard.subscribeEvents((event) => {
  if (event.kind === "screenshot") {
    console.warn("检测到截屏行为");
  } else if (event.kind === "recording") {
    console.warn("录屏状态变更:", event.isRecording);
  }
});

// 页面销毁时释放监听与防护
sub.unsubscribe();
await guard.resetPreventScreenshot();
await guard.resetPrivacyOverlay();
guard.dispose();
```

---

## 五、多实例隔离、跨端行为与错误码处理

### 1. Owner 栈与自动释放规则

- **有序 Owner 栈**（`systemUi.set`、`systemUi.setMode`、`orientation.set`、`screen.setBrightness`、`screenProtection.setPrivacyOverlay`）：
  - 在多 MiniApp / Hybrid 容器共存时，新声明的栈顶实例生效；非栈顶实例更新偏好会返回 `{ applied: false, queued: true }`，不会抢占当前前台画面。
  - 当持有状态的实例调用 `{ reset: true }`、切后台 `deactivate` 或销毁 `dispose` 时，系统会自动恢复上一个仍活跃的 Owner 或宿主默认基线。
- **引用聚合**（`screen.setKeepAwake`、`screenProtection.setPreventScreenshot`）：
  - 只要任意活跃前台实例请求 `true`，功能保持开启；所有持有者释放或退出后自动关闭。

### 2. 跨端兼容（Web / 微信小程序 / Studio Preview）

- `pocket_platform` 的旋转、系统栏、亮度、常亮、外部跳转均已接入 `host-compat.js`，Web / 微信 / Studio Preview 下可做同构参数校验与 Best-Effort 适配（如 Web `screen.orientation.lock`、`window.open`，微信 `wx.setKeepScreenOn`、`wx.setScreenBrightness`）。
- `pocket_device_info` 与 `pocket_screen_protection` 为原生可选插件：在未注册插件的桌面预览或 Web 宿主上会抛出可识别的 `capability_unavailable` / `unsupported` 错误，业务侧使用 `isUnsupportedPlatformError(error)` 兜底即可。

### 3. 常见错误码速查

| 错误码 | 触发原因 | 处理建议 |
| :--- | :--- | :--- |
| `capability_unavailable` / `unconfigured` | 宿主未注册对应插件，或 Guest `manifest.json` 未声明 | 确认 `PocketAppConfig.pluginFactories` 与 `manifest.json`；使用 `isUnsupportedPlatformError` 降级 |
| `plugin_permission_denied` / `capability_denied` | 宿主 `allowedPermissions` 或 Guest `permissions` 缺少权限 | 补齐 `deviceInfo.read` / `screenProtection.control` / `screenProtection.observe` |
| `unsupported` | 当前 OS/环境不支持（如桌面端调用 `setPreventScreenshot`） | 按平台降级提示或忽略 |
| `invalid_argument` | 参数越界或格式非法（如亮度不在 `[0, 1]`、模式枚举错误、`file://` 等危险 URL） | 检查传入参数类型与取值范围 |
| `url_not_allowed` | 外部链接未命中 `PocketExternalLinkPlugin` 的 `allowedSchemes` / `allowedHosts` | 在宿主初始化白名单中添加合法域名或 Scheme |

---

[宿主与硬件](Host-and-Hardware.md) · [能力与平台索引](Capabilities.md) · [API 与排障](API-and-Troubleshooting.md)
