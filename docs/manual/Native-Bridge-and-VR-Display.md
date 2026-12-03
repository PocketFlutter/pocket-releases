# 通用原生桥接、VR 外接投屏与双向混合路由使用指南（Native Bridge & VR Display）

`pocket_native_bridge`（Flutter / Dart + iOS Swift + Android Kotlin / C99 JNI 宿主插件）与 `@pocket/ui/native-bridge`（Guest JS / TS SDK）共同构成 Pocket 的 **按需可选原生桥接体系**。与 `pocket_hardware`、`pocket_dio` 等可选插件一致，核心 L0 运行时 `pocket_sdk` 不强制打包任何原生桥接逻辑；只有当宿主主动引入 `pocket_native_bridge` 并注册 `PocketNativeBridgePlugin` 时，Guest 才可通过 `manifest.json` 声明按需使用。

它在一个统一插件内覆盖四类核心能力，并同时支持 **Flutter 3.50+ 零 `MethodChannel` 直连（C ABI FFI / JNI）** 与 **Flutter 3.35+ `MethodChannel` / `EventChannel` 自动兼容**：

1. **嵌入式原生/Flutter 视图插槽（`<NativeView />`）**：在 PocketJS 排版树中原生混排 `Flutter` 组件或 iOS `UIView` / Android 原生 View（如 `flutter.vr_glasses_stage`、`native.vr_touchpad`、`native.route_picker`），支持双向 `props` 同步、命令式 `handle.invoke(...)` 与事件流 `onEvent`。
2. **VR / 外接双屏投屏与激光遥控（External Display Casting）**：支持外接屏幕发现、目标选择、`requestId` 所有权隔离、双端 `controlState` / `phoneSpec` 实时同步、`PocketRemotePointerController` + `PocketRemotePointerOverlayHost` 相对位移虚拟指针操控，以及模拟器/桌面环境 `SimulatedExternalDisplayTransport` 自动模拟回退。
3. **双向混合路由栈（`pocket://` ↔ `flutter://` ↔ `native://`）**：单份权威 LIFO 路由栈协调 PocketJS 子路由、Flutter `Navigator` 页面与 OS 原生页面（iOS `UINavigationController` / Android 全屏 `Dialog` + `OnBackPressedCallback`），支持结构化返回结果与 `canPopInPocket` 侧滑/系统返回键锁联动。
4. **原生系统能力、有状态对象、容器与反向 Host→JS RPC**：支持设备信息/分享/弹窗/外链、有状态原生对象（`native.object.*`）、原生容器（`native.container.*`）及宿主主动调用 Guest 方法（`hostContext.invokeGuest` / `exposeGuestMethod`）。

---

## 一、架构总览

```
┌───────────────────────────────────────────┐
│   PocketJS Guest (@pocket/ui/native-bridge)│
│  • createPocketNativeBridgeClient(host)   │
│  • <NativeView /> · NativeContainerScope  │
│  • system / views / objects / containers  │
│  • display.* / router.* / exposeGuestMethod│
└─────────────────────▲─────────────────────┘
                      │ 32 个 native.* 能力请求 / Stream 事件 + __surfaces (nativeView)
┌─────────────────────▼─────────────────────┐
│   Flutter Host (pocket_native_bridge)     │
│  PocketNativeBridgePlugin                 │
│  ├─ PocketSystemCapabilitiesModule        │
│  ├─ PocketExternalDisplayModule           │
│  ├─ PocketHybridRouterModule              │
│  └─ 自定义 PocketNativeModule / Showcase  │
└──────┬─────────────────────────────┬──────┘
       │ Flutter 3.50+ (.auto/.direct)│ Flutter 3.35+ / 桌面回退 (.methodChannel / auto)
       ▼                             ▼
 Direct FFI / C99 JNI           MethodChannel / EventChannel
 (iOS @_cdecl / Android .so)    (dev.pocketjs.native_bridge/*)
       │                             │
       └──────────────┬──────────────┘
                      ▼
       iOS Swift / Android Kotlin 原生实现
  • iOS: UIWindowScene / UINavigationController / AVRoutePickerView
  • Android: DisplayManager / Presentation / Dialog + OnBackPressedCallback
  • Headless / 模拟器 / 无物理外屏: SimulatedExternalDisplayTransport
```

### 能力域总览（共 32 个 `native.*` 能力）

| 能力域 | 能力名称清单 | 说明 |
| --- | --- | --- |
| **系统与发现** | `native.system.capabilities`、`native.system.deviceInfo`、`native.system.openUrl`、`native.system.share`、`native.system.alert` | 查询活跃传输模式、模块列表与已注册视图/对象/容器类型；调用系统弹窗、分享、外链与设备信息 |
| **嵌入式视图** | `native.view.listTypes`、`native.view.invoke`、`native.view.events` | 配合 `@pocket/ui/native-bridge` `<NativeView />` 在 JS 布局内渲染 Flutter/原生视图，按 `instanceId`/`viewType`/`event` 过滤事件 |
| **有状态对象** | `native.object.listTypes`、`native.object.create`、`native.object.invoke`、`native.object.dispose`、`native.object.events` | 管理带句柄的原生控制器（如 `native.vr_session`），支持方法调用、句柄级事件订阅与显式释放 |
| **原生容器** | `native.container.listTypes`、`native.container.create`、`native.container.invoke`、`native.container.close`、`native.container.events` | 管理托管容器生命周期（如 `'external_display'`、`'split_preview'`、`'hybrid_route'`） |
| **外接/VR 投屏** | `native.display.status`、`native.display.selectTarget`、`native.display.start`、`native.display.stop`、`native.display.setControlState`、`native.display.events` | 查询可用显示器、选定目标、按 `requestId` 启停投屏、同步手机遥控面板状态并接收 `display`/`touch`/`control`/`preview` 事件 |
| **双向混合路由** | `native.router.push`、`native.router.pop`、`native.router.replace`、`native.router.stack`、`native.router.setCanPop`、`native.router.events` | 统一驱动 `pocket://`、`flutter://`、`native://` 三栈联动与返回锁协商 |
| **反向 RPC** | `native.guest.register`、`native.guest.respond` | 将 JS 方法注册给宿主，允许 Flutter/原生视图反向调用 `invokeGuest(method, params)` 并取得结构化结果 |

---

## 二、双版本传输兼容性（Flutter 3.50+ Direct FFI/JNI 与 3.35+ MethodChannel）

通过 `PocketNativeTransportMode` 枚举，宿主无需修改依赖锁文件即可兼容两代 Flutter 通信通道：

| 模式 (`PocketNativeTransportMode`) | 行为 | 适用场景 |
| --- | --- | --- |
| `PocketNativeTransportMode.auto` *(默认)* | 在进程符号表存在直接 C ABI 符号时自动启用 **Zero-MethodChannel Direct FFI/JNI**（`activeTransport: "direct_ffi"`）；在 Flutter 3.35–3.49、桌面或未链接直接符号的环境自动无感回退至 `MethodChannel`/`EventChannel`（`activeTransport: "method_channel"`）。 | 绝大多数生产应用与开源 SDK 接入推荐默认使用。 |
| `PocketNativeTransportMode.direct` | 强制使用直连 C ABI 通道（iOS 通过 `DynamicLibrary.process()` 查找 `@_cdecl` 符号，Android 加载 `libpocket_native_bridge_direct.so` JNI C99 符号），完全不创建对应 `MethodChannel`/`EventChannel`。 | Flutter 3.50+ 且需要确定性验证零 `MethodChannel` 路径。 |
| `PocketNativeTransportMode.methodChannel` | 显式强制走传统 `MethodChannel`/`EventChannel`。 | Flutter 3.35+ 旧宿主、需要显式走平台通道回归排查时。 |

- **事件一致性保障**：无论处于直连模式还是 `MethodChannel` 模式，`DirectPocketExternalDisplayTransport` 与 `MethodChannelPocketExternalDisplayTransport` 都会通过 `_normalizeNativeEvent()` 对无物理屏幕（如 iOS 模拟器）发出的空 `targets` 事件补齐 `SimulatedExternalDisplayTransport` 预设目标，避免模拟器上目标列表被初始异步事件清空。
- **JS 运行时自检**：Guest 可调用 `const caps = await bridge.system.capabilities()` 读取 `caps.transportMode`（`'auto'` / `'direct'` / `'methodChannel'`）与 `caps.activeTransport`（`'direct_ffi'` / `'method_channel'`）。

---

## 三、Flutter 宿主侧接入指南（`pocket_native_bridge`）

### 1. 添加依赖（`pubspec.yaml`）

`pocket_native_bridge` 为可选插件，可在包含该包的 SDK 源码（或对应发布后的 Git/路径依赖）中按需引入：

```yaml
dependencies:
  flutter:
    sdk: flutter
  pocket_sdk:
    path: ../pocket/sdk
  pocket_native_bridge:
    path: ../pocket/sdk/packages/pocket_native_bridge
```

> 若宿主使用了 `bridge.router` 协同侧滑返回或 Android/iOS 物理外接屏，建议同时为应用根节点包裹 `PocketRemotePointerOverlayHost`（用于承载全局激光遥控浮层）并维护一个外层 `GlobalKey<NavigatorState>`（使 `flutter://` 路由可压入 `PocketView` 之上的 Flutter 页面）。

### 2. 在 `PocketAppConfig` 中注册插件与模块

```dart
import 'package:flutter/material.dart';
import 'package:pocket_native_bridge/pocket_native_bridge.dart';
import 'package:pocket_sdk/pocket_sdk.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

PocketPlugin buildNativeBridgePlugin(PocketViewController controller) {
  final directChannel = PocketNativeDirectChannel.shared;
  return PocketNativeBridgePlugin(
    controller: controller,
    // 支持 PocketNativeTransportMode.auto（默认）/ .direct / .methodChannel
    transportMode: PocketNativeTransportMode.auto,
    directChannel: directChannel,
    modules: <PocketNativeModule>[
      // 1) 外接屏幕与 VR 双屏投屏能力
      PocketExternalDisplayModule(
        directChannel: directChannel,
        simulatedTargets: const <PocketExternalDisplayTarget>[
          PocketExternalDisplayTarget(
            id: simulatedVrGlassesTargetId,
            name: simulatedVrGlassesTargetName,
            kind: 'simulated',
          ),
          PocketExternalDisplayTarget(
            id: simulatedAirPlayTargetId,
            name: simulatedAirPlayTargetName,
            kind: 'simulated',
          ),
        ],
      ),
      // 2) 可选：官方 Showcase 演示模块（提供 flutter.vr_glasses_stage / native.vr_touchpad / native.route_picker / native.vr_session）
      const PocketVrShowcaseModule(),
      // 3) 双向混合路由栈（支持 pocket://, flutter://, native://）
      PocketHybridRouterModule(
        navigatorKey: appNavigatorKey,
        directChannel: directChannel,
        routeBuilders: <String, PocketHybridRouteWidgetBuilder>{
          ...PocketVrShowcaseModule.defaultRouteBuilders(),
          'flutter://my-settings': (context, entry, router) => MySettingsPage(
            entry: entry,
            router: router,
          ),
        },
      ),
      // 4) 可选：业务自定义模块
      MyCustomNativeModule(),
    ],
  );
}

final PocketAppConfig hostConfig = PocketAppConfig(
  appId: 'com.example.myapp',
  // 嵌入式 <NativeView /> 依赖 ui.compositor-surfaces 权限
  additionalCapabilities: const <String>{'ui.compositor-surfaces'},
  pluginFactories: <PocketPluginFactory>[
    buildNativeBridgePlugin,
  ],
);
```

若需要虚拟激光指针覆盖整个宿主应用界面，可在 `MaterialApp` 中包裹 `PocketRemotePointerOverlayHost`：

```dart
MaterialApp(
  navigatorKey: appNavigatorKey,
  builder: (context, child) => PocketRemotePointerOverlayHost(
    child: child ?? const SizedBox.shrink(),
  ),
  home: PocketApp(config: hostConfig, /* ... */),
);
```

### 3. 编写自定义业务模块（`PocketNativeModule`）

通过实现 `PocketNativeModule`，业务宿主可以在不改动核心 SDK 的前提下扩展自己的视图、对象、容器，并在其中通过 `hostContext.invokeGuest(...)` 反向调用 PocketJS 方法：

```dart
class MyCustomNativeModule implements PocketNativeModule {
  @override
  String get id => 'app.custom.native';

  @override
  String get description => 'Custom Flutter widgets & stateful controllers for JS.';

  @override
  void registerInto(PocketNativeRegistry registry) {
    // 注册嵌入式 <NativeView type="flutter.player_hud" />
    registry.registerViewFactory(
      PocketNativeViewFactory(
        descriptor: const PocketNativeViewDescriptor(
          type: 'flutter.player_hud',
          title: 'Player HUD',
          surfaceKind: 'flutter',
          interactive: true,
        ),
        builder: (context, slot, hostContext) {
          final title = '${slot.props['title'] ?? 'Untitled'}';
          return Container(
            color: const Color(0xFF101827),
            alignment: Alignment.center,
            child: ElevatedButton(
              onPressed: () async {
                // 通知 JS <NativeView onEvent={...} />
                slot.sendEvent('hudTap', <String, dynamic>{'title': title});
                // 或反向调用 Guest 已暴露的 RPC 方法并拿回结果
                final reply = await hostContext.invokeGuest(
                  'vr.pingFromHost',
                  <String, dynamic>{'source': 'flutter.player_hud'},
                );
                debugPrint('Guest replied: $reply');
              },
              child: Text('HUD: $title'),
            ),
          );
        },
      ),
    );

    // 注册有状态对象：bridge.objects.create('native.custom_session', ...)
    registry.registerObjectFactory(
      PocketNativeObjectFactory(
        descriptor: const PocketNativeObjectDescriptor(
          type: 'native.custom_session',
          methods: <String>['getStatus', 'reset'],
          events: <String>['changed'],
        ),
        creator: (handleId, args, hostContext) =>
            _MyCustomSessionObject(handleId),
      ),
    );
  }
}
```

> **提示**：对于无 `context` 的命令式视图控制（如 JS 调用 `handle.invoke('recenter', ...)`），可在构建的 `StatefulWidget.initState()` 中调用 `hostContext.registerViewController(slot.instanceId, controller)`，并在 `dispose()` 时调用 `hostContext.unregisterViewController(slot.instanceId, controller)`。

### 4. iOS 与 Android 原生平台说明

- **iOS**：
  - SwiftPM 清单与 Podspec 已内置 `PocketNativeBridgePlugin`、`PocketExternalDisplaySession`（`UIWindowScene` / 外接屏切换及 iOS 27 `UISceneAccessory` 兼容路径）、`PocketDynamicTouchpadController`、`PocketHybridRouterBridge`（`UINavigationController` + `interactivePopGestureRecognizer` 联动），以及 `PocketNativeBridgeDirectCBridge`（导出 `@_cdecl` 直接 C ABI 符号，在 Flutter 3.50+ 无需经过 `MethodChannel`）。
- **Android**：
  - CMake 自动编译 `libpocket_native_bridge_direct.so`（C99 JNI 桥接），并在包内 `android/consumer-rules.pro` 自动附带 ProGuard / R8 `-keep` 规则，保障 Release 混淆构建不会裁掉 `PocketNativeBridgeDirectBridge.invokeDirectUtf8`、`onDirectEventListenerAttached` 等入口。
  - 原生投屏基于 Android `DisplayManager` / `MediaRouter` / `Presentation`；混合原生路由 `native://` 使用全屏 `Dialog` + `OnBackPressedCallback` 与 `canPopInPocket` 状态联动。

---

## 四、Guest JS / TS 侧接入指南（`@pocket/ui/native-bridge`）

### 1. 在 `manifest.json` 声明所需能力

至少在 `capabilities.requires` 中开启渲染合成视图所需的 `"ui.compositor-surfaces"`，并在 `capabilities.optional`（或 `requires`）按需列出用到的 `native.*` 能力：

```json
{
  "capabilities": {
    "requires": ["ui.compositor-surfaces"],
    "optional": [
      "native.system.capabilities",
      "native.system.deviceInfo",
      "native.system.openUrl",
      "native.system.share",
      "native.system.alert",
      "native.view.listTypes",
      "native.view.invoke",
      "native.view.events",
      "native.object.listTypes",
      "native.object.create",
      "native.object.invoke",
      "native.object.dispose",
      "native.object.events",
      "native.container.listTypes",
      "native.container.create",
      "native.container.invoke",
      "native.container.close",
      "native.container.events",
      "native.display.status",
      "native.display.selectTarget",
      "native.display.start",
      "native.display.stop",
      "native.display.setControlState",
      "native.display.events",
      "native.router.push",
      "native.router.pop",
      "native.router.replace",
      "native.router.stack",
      "native.router.setCanPop",
      "native.router.events",
      "native.guest.register",
      "native.guest.respond"
    ]
  }
}
```

### 2. 初始化与生命周期管理

```tsx
import { onCleanup, onMount } from "solid-js";
import { createHostBridge } from "@pocket/ui";
import { createPocketNativeBridgeClient } from "@pocket/ui/native-bridge";

const host = createHostBridge();
const bridge = createPocketNativeBridgeClient(host);

onCleanup(() => {
  bridge.dispose();
  host.dispose();
});
```

### 3. 嵌入式原生 / Flutter 视图（`<NativeView />`）

```tsx
import { createSignal } from "solid-js";
import { NativeView, type NativeViewHandle } from "@pocket/ui/native-bridge";

const [stageHandle, setStageHandle] = createSignal<NativeViewHandle | undefined>();

<NativeView
  type="flutter.vr_glasses_stage"
  bridge={bridge}
  class="w-full h-[220]"
  radius={12}
  interactive
  props={{
    program: "Cinema 4K",
    resolution: "4K 90Hz",
    cursorX: 0.5,
    cursorY: 0.5,
  }}
  onReady={(handle) => setStageHandle(handle)}
  onEvent={(ev) => {
    console.log("view event:", ev.event, ev.payload);
  }}
/>;

// 命令式调用宿主视图控制器方法
await stageHandle()?.invoke("resetCursor");
```

### 4. VR / 外接投屏与手机遥控状态同步

```tsx
const unsubDisplay = bridge.display.subscribeEvents((ev) => {
  if (ev.type === "display" && ev.status) {
    setDisplayStatus(ev.status);
  } else if (ev.type === "touch") {
    // ev.payload.deltaX / deltaY / phase 驱动光标或 3D 视角
  } else if (ev.type === "control") {
    // 宿主或外屏遥控按键反馈：ev.action ("pause" | "help" | "end" | ...)
  }
});
onCleanup(unsubDisplay);

// 查询可用显示器并在 iOS 模拟器/桌面自动使用 simulatedTargets
const status = await bridge.display.status();
if (status.targets.length > 0) {
  await bridge.display.selectTarget(status.targets[0].id);
}

// 启动投屏并下发动态手机端遥控规格 phoneSpec
const started = await bridge.display.start({
  targetId: status.targets[0]?.id,
  requestId: "cast-req-1",
  title: "Pocket VR Deck",
  route: "/vr-native",
  controlState: {
    connected: true,
    paused: false,
    bridgeGeneration: 1,
    statusMessage: "Cinema 4K · PLAYING",
    phoneSpec: {
      title: "Pocket VR Deck",
      subtitle: "Cinema 4K · 4K 90Hz · PRESENTING",
      hint: "Slide to aim laser · Tap to click hotspot",
      accentHex: "#6366F1",
    },
  },
});

// 结束本次由 requestId 持有的投屏会话
await bridge.display.stop(started.requestId);
```

### 5. 有状态对象与原生容器（`objects` / `containers` / `<NativeContainerScope />`）

```tsx
// 1) 有状态对象（例如 native.vr_session）
const session = await bridge.objects.create("native.vr_session", {
  program: "Cinema 4K",
  paused: false,
});
const stopObjEvents = session.onEvent((event, payload) => {
  console.log("object event:", event, payload);
});
await session.invoke("setProgram", { program: "Spatial Game" });

onCleanup(() => {
  stopObjEvents();
  void session.dispose();
});

// 2) 原生容器（支持命令式 API 或 Solid 组件 <NativeContainerScope />）
const container = await bridge.containers.create({
  type: "split_preview",
  title: "Phone Controller Preview",
  params: { route: "/vr-native" },
});
await container.invoke("showPreview");
// 关闭并释放
await container.close();
```

### 6. 双向混合路由与返回锁协调（`bridge.router`）

`bridge.router` 允许 PocketJS 与 Flutter (`flutter://`)、原生页面 (`native://`) 相互 Push 并传递结构化返回值：

```tsx
// 监听混合栈变动与宿主系统返回请求
const unsubRouter = bridge.router.subscribeEvents((ev) => {
  if (ev.type === "stackChanged") {
    console.log("depth =", ev.depth, "nativeGestureEnabled =", ev.nativeGestureEnabled);
  } else if (ev.type === "backRequested") {
    // 当 canPopInPocket = true 时，OS 系统返回/边缘侧滑会被拦截并转发到这里给 JS 处理
    if (helpOpen()) {
      setHelpOpen(false);
    } else {
      void bridge.router.setCanPop(false);
    }
  }
});
onCleanup(unsubRouter);

// Push 一个 Flutter 原生路由，并等待其应用/取消返回值
const launch = await bridge.router.push("flutter://vr-settings", {
  title: "Flutter VR Settings",
  params: { program: "Cinema 4K", resolution: "4K 90Hz" },
});
const res = await launch.result;
if (!res.cancelled && res.value) {
  console.log("Returned from Flutter page:", res.value);
}

// 锁定原生边缘侧滑（由 Pocket JS 内部优先处理返回，例如关闭弹窗）
await bridge.router.setCanPop(true);
```

### 7. 反向 Host → JS RPC 与系统调用

```tsx
// 向宿主暴露方法，使原生代码能通过 hostContext.invokeGuest("vr.pingFromHost", ...) 主动访问 JS 状态
await bridge.exposeGuestMethod("vr.pingFromHost", (params) => ({
  ok: true,
  ack: "PONG",
  echo: params,
}));
onCleanup(() => void bridge.unexposeGuestMethod("vr.pingFromHost"));

// 系统能力探测与原生活动调用
const caps = await bridge.system.capabilities();
const info = await bridge.system.deviceInfo();
await bridge.system.alert({
  title: "Native Bridge Ready",
  message: `Running on ${info.platform} (${caps.activeTransport ?? "method_channel"})`,
  actions: ["OK"],
});
await bridge.system.share({ title: "Pocket VR", text: "Connected to External Display" });
```

---

## 五、在 Showcase Demo 中体验 VR 投屏与混合路由

仓库内置的 Showcase 应用（入口 Route `"vr-native"`）完整串联了全部能力：
- **打开入口**：启动 Demo Showcase 后进入 **UI** 标签页点击 **Open VR & Native Bridge**，或通过深度链接 `/vr-native`、`/vr`、`/native-bridge` 直达。
- **页面功能卡片**：
  1. **External Display & VR Casting**：实时显示 `DIRECT FFI/JNI` / `METHOD CHANNEL` 传输徽章、`MODE: AUTO`、嵌入式 `native.route_picker`、目标切换、`Quick Dual-Screen Cast` 与 `Stop Casting`。
  2. **Pocket-Controlled Dual UI (Flutter + Native)**：同时渲染 `<NativeView type="flutter.vr_glasses_stage" />`（Flutter 眼镜端画面）与 `<NativeView type="native.vr_touchpad" />`（由 JS 动态下发 `phoneSpec` 的手机遥控器），实时测试滑动遥控光标、复位、点击热点及 `Host -> JS vr.pingFromHost`。
  3. **Bidirectional Hybrid Navigation**：点击 **Push Flutter Settings** 进入 `flutter://vr-settings` 修改节目/主题/分辨率，再点击 **Push Native Controller** 进入原生 `native://vr-controller` 校准，逐级返回并自动回写状态到 Pocket 舞台；同时提供 `setCanPop`、`replace` 与 `stack` 实时观察。
  4. **Capability, Native Objects & System Calls**：触发 `native.vr_session` 对象、`split_preview` 预览容器以及系统弹窗、分享、打开链接。

---

## 六、平台支持矩阵与常见问题排障

### 平台支持状态

| 平台 | 传输方式 | 外接投屏 / 模拟 | 混合原生路由 (`native://`) | 验证证据 |
| --- | --- | --- | --- | --- |
| **iOS（真机与 Apple Silicon 模拟器）** | Flutter 3.50+ 直连 FFI（`@_cdecl`）+ `MethodChannel` 双兼容 | 真机外部 `UIWindowScene`；模拟器自动启用 `SimulatedExternalDisplayTransport`（双模拟目标） | `UINavigationController` Push / Pop 与 `interactivePopGestureRecognizer` 联动 | 已通过 GitHub Actions Apple Silicon iOS 模拟器端到端集成测试（`vr_native_bridge_simulator_test`）及 `direct_transport_test` |
| **Android** | C99 JNI (`libpocket_native_bridge_direct.so`) + `MethodChannel` 双兼容；内置 `consumer-rules.pro` 混淆规则 | `DisplayManager` / `MediaRouter` / `Presentation` | 全屏 `Dialog` + `OnBackPressedCallback` 与 `canPopInPocket` 联动 | 已通过 GitHub Actions Android `:pocket_native_bridge:assembleDebug` CMake JNI + Kotlin 编译与 Dart/Rust/TS 单元测试 |
| **桌面端 / 无头测试** | `MethodChannel` 缺席时优雅降级 / 模拟模式 | 默认使用 `SimulatedExternalDisplayTransport` | 退回应用内注册的 Flutter `routeBuilders` 或轻量展示栈 | 已通过 `pocket_native_bridge` 全套单元测试与 Showcase Widget 测试 |
| **Web / 微信小程序目标** | 浏览器 / 小程序无本地 Flutter 原生插件环境 | 如需在 Web 上运行同一份 JS 页面，宿主侧应显式注册 Web 适配器，或允许降级为不支持错误并处理捕获 | Web 端建议使用 `@pocket/ui` 纯 JS 路由 | 无原生宿主依赖，属于 Web SDK 外延宿主适配 |

### 常见问题排障

1. **`<NativeView />` 显示 `Native view unavailable: ...`**：
   - 检查 `manifest.json` 的 `capabilities.requires` 是否已加入 `"ui.compositor-surfaces"`，以及宿主 `PocketAppConfig.additionalCapabilities` 是否放行 `'ui.compositor-surfaces'`。
   - 核对宿主 `modules` 中注册的 `PocketNativeViewDescriptor.type` 与 JSX `<NativeView type="..." />` 字符串完全一致。
2. **调用 `bridge.display.*` / `bridge.router.*` 报未授权或不可用错误**：
   - 确认对应 `native.*` 能力名已写入 Guest `manifest.json` 的 `capabilities.optional`（或 `requires`）。
   - 确认宿主已在 `PocketAppConfig.pluginFactories` 注册 `PocketNativeBridgePlugin`。
3. **`activeTransport` 显示 `method_channel` 而非 `direct_ffi`**：
   - 确认宿主 Flutter 运行于 3.50+ 且已在目标平台打包阶段正确链接原生插件库（iOS Pod/SwiftPM 已集成，Android `.so` 与 ProGuard 规则未被剔除）；可通过 `transportMode: PocketNativeTransportMode.direct` 严格校验直连符号是否存在。
4. **iOS / Android 无法侧滑或点击系统返回键退出界面**：
   - 调用 `await bridge.router.stack()` 检查 `canPopInPocket` 状态：当 `canPopInPocket == true` 时原生边缘侧滑和系统返回被锁定并作为 `backRequested` 事件派发给 JS；完成内部回退后请调用 `await bridge.router.setCanPop(false)` 归还宿主手势控制权。
