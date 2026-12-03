# 局域网远程日志调试独立包使用指南（LAN Remote Log）

`pocket_remote_log`（Flutter / Dart 宿主包）与 `@pocket/remote_log`（Guest JS / TS 包）组成独立的双向局域网调试日志通道。在本地开发与真机局域网联调期间，Studio 会自动将回调地址写回局域网 `host.json`；真机侧零配置发现后，即可将 **Flutter 日志 / 异常、`PocketSession` 热更新与崩溃日志、Guest JS `console.*` 与未捕获异常** 实时回传并在 Studio 界面实时查看。

---

## 一、核心特性与架构总览

1. **局域网 `host.json` 自动回写（零手动改地址）**
   - 当 Pocket Studio 通过局域网 HTTP（`192.168.x.x`、`10.x.x.x`、`172.16–31.x.x`、`localhost`、`*.local`）提供更新服务时，动态在返回的 `host.json` 中注入 `POCKET_DEBUG_LOG_CALLBACK_URL` 与 `debug` 区块。
   - **无需重新构建 `.qjbc`/`.pak`**：在 Studio 版本面板开关切换或修改自定义回调 URL（`PUT /api/remote-log/config`）后，客户端下次拉取 `host.json` 即生效。
2. **双端默认采集**
   - **Flutter / 宿主侧（`pocket_remote_log`）**：自动拦截 `debugPrint`、`FlutterError.onError`、`PlatformDispatcher.instance.onError`，并通过 `PocketRemoteLogSink` 包装 `PocketDiagnosticsSink`，无损透传 `PocketSession` 生命周期与崩溃日志（同时保留本地文件诊断落盘）。
   - **Guest JS 侧（`@pocket/remote_log`）**：通过 `PocketRemoteLogPlugin` 向 Guest 暴露可选能力 `remote_log.write` / `remote_log.batch`，`installConsoleHook(host)` 自动转发 `console.debug/log/info/warn/error`、`error` 和 `unhandledrejection`。
3. **生产 CDN 安全隔离**
   - **COS / Cloudflare HTTPS 自动剥离**：发布到腾讯云 COS 或 Cloudflare R2（HTTPS 公网源）时，`rebaseStudioHostDescriptorForCos` 与 `rebaseHostDescriptorForCloudflare` 会自动删除 `debug`、`POCKET_DEBUG_LOG_CALLBACK_URL` 和 `POCKET_DEBUG_LOG_TOKEN`。
   - **宿主侧强制私网校验**：默认 `allowPrivateLanOnly: true`，若 `logCallbackUrl` 非私有局域网 IP（或不在允许的 `host` 列表内），客户端自动静默降级为 no-op，绝不外泄日志。

```
┌───────────────────────────┐        GET /.../latest.json         ┌──────────────────────────────┐
│      Pocket Studio        │ ──────────────────────────────────▶ │     Flutter Host App         │
│  (LAN HTTP Update Server) │   注入 debug.logCallbackUrl/Token    │   pocket_remote_log           │
│                           │                                     │  • attachFlutter()           │
│  POST /_pocket_debug/logs │ ◀────── HTTP Batch (X-Token) ────── │  • PocketRemoteLogSink       │
│  GET  /api/remote-log/... │                                     │  • PocketRemoteLogPlugin     │
│  SSE  /api/remote-log/... │                                     └──────────────▲───────────────┘
└────────────┬──────────────┘                                                    │ host.request
             │ SSE 实时推送                                                        │ ('remote_log.batch')
             ▼                                                    ┌──────────────┴───────────────┐
   Studio 实时远程日志面板                                          │   Guest JS (@pocket/remote_log)│
                                                                  │  • installConsoleHook(host)  │
                                                                  │  • createRemoteLogger(host)  │
                                                                  └──────────────────────────────┘
```

---

## 二、Studio 局域网配置与界面控制

### 1. 自动生成与动态覆写规则

在 Studio 的版本与发布响应中，`rebaseAggregateHostResponse` 会检查以下条件：
- 当前请求 `origin` 为 **HTTP 且命中局域网地址**（或显式配置了允许的回调地址）；
- 远程日志开关处于开启状态（默认在局域网模式下开启）。

满足条件时，返回的 `host.json` 会动态附加：

```json
{
  "POCKET_DEBUG_LOG_CALLBACK_URL": "http://192.168.50.120:8971/_pocket_debug/logs",
  "debug": {
    "logCallbackUrl": "http://192.168.50.120:8971/_pocket_debug/logs",
    "logToken": "<64-hex 会话令牌>",
    "projectId": "xingqi"
  }
}
```

### 2. Studio UI 开关、自定义回调与持久化

在 Studio 页面的 **版本列表 / 远程调试日志** 区域支持以下操作：
- **启用 / 停用开关**：关闭后，所有后续 `host.json` 响应不再携带 `debug` 与 `POCKET_DEBUG_LOG_CALLBACK_URL`，已连接设备在刷新配置后停止上报。
- **自定义回调 URL 覆写**：可填写另一台开发机或代理接收器的 HTTP URL（例如 `http://192.168.50.88:9999/_pocket_debug/logs`）。填入外部自定义 URL 时，Studio 不会把自身会话 `logToken` 暴露给第三方地址。
- **实时 SSE 日志查看器**：支持按 `projectId`、`appId`、`level`（`debug` / `info` / `warn` / `error` / `crash`）筛选，一键清空历史日志（默认保留最近 1000 条环形缓冲）。
- **配置持久化路径**：保存在工作区根目录下的 `remote-log-settings.json`。
- **环境变量覆写**：
  - `POCKET_EDITOR_REMOTE_LOG_ENABLED=true|false`
  - `POCKET_EDITOR_REMOTE_LOG_CALLBACK_URL=http://192.168.x.x:8971/_pocket_debug/logs`

---

## 三、获取与安装独立包

可以从 [PocketFlutter/pocket-releases Releases](https://github.com/PocketFlutter/pocket-releases/releases) 下载对应版本的 `pocket-remote-log-<version>.tar.gz` / `.zip`，或直接通过 `pocket-open-sdk`（`0.1.41+` 已内置）和 GitHub Packages 引用：

- **独立 Release 归档包结构**：
  - `WIKI.md` / `README.md` / `docs/REMOTE_LOG_PACKAGE.md`
  - `flutter/pocket_remote_log/`（Dart/Flutter 独立包源码）
  - `js/pocket_remote_log/`（零依赖 TypeScript/ESM 独立包源码）
  - `manifest.json`（版本号、PocketJS 上游基线 SHA 与全文件 SHA-256 清单）

---

## 四、Flutter 宿主侧接入（`pocket_remote_log`）

### 1. 添加依赖（`pubspec.yaml`）

若已接入 `pocket-open-sdk`（`sdk-v0.1.41+`）：

```yaml
dependencies:
  pocket_sdk:
    git:
      url: https://github.com/PocketFlutter/pocket-open-sdk.git
      path: sdk
      ref: sdk-v0.1.41
  pocket_system:
    git:
      url: https://github.com/PocketFlutter/pocket-open-sdk.git
      path: sdk/packages/pocket_system
      ref: sdk-v0.1.41
  pocket_remote_log:
    git:
      url: https://github.com/PocketFlutter/pocket-open-sdk.git
      path: sdk/packages/pocket_remote_log
      ref: sdk-v0.1.41
```

若使用独立 Release 压缩包，可将解压后的 `flutter/pocket_remote_log` 放回 `open-sdk/sdk/packages/pocket_remote_log` 目录并以 `path:` 引用，或直接拷贝 `lib/`。

### 2. 初始化与挂载（推荐用法）

```dart
import 'package:pocket_diagnostics/pocket_diagnostics.dart';
import 'package:pocket_remote_log/pocket_remote_log.dart';
import 'package:pocket_system/pocket_system.dart';

Future<PocketSystemHost> bootLanDebugHost() async {
  final hostConfig = await PocketHostConfig.load(
    Uri.parse('http://192.168.50.120:8971/test/pocket/editor/app.id/latest.json'),
    allowInsecureHttpHosts: const {'192.168.50.120'},
  );

  // 1) 从 host.json 的 `debug` 块自动创建客户端（非局域网发布包返回非激活状态）
  final remoteLog = PocketRemoteLogClient.fromHostConfig(
    hostConfig,
    deviceName: 'DevPhone',
  );

  // 2) 采集 Flutter debugPrint / FlutterError / PlatformDispatcher 未捕获异常
  final flutterHandle = remoteLog.attachFlutter(
    appId: hostConfig.systemUI.appId,
  );

  // 3) 自动为 systemUI 和所有 mini apps 挂载：
  //    - PocketRemoteLogSink (代理转发到本地 PocketHostDiagnostics + 远程批量上报)
  //    - PocketRemoteLogPlugin (向 Guest JS 暴露 remote_log.write / remote_log.batch)
  final wiredConfig = remoteLog.attachHostConfig(
    hostConfig,
    delegateDiagnostics: PocketHostDiagnostics(),
  );

  // 4) 若使用动态审批回调，也可直接复用：
  return PocketSystemHost.fromHostConfig(
    config: wiredConfig,
    approveSystemUI: remoteLog.approveSystemUI,
    approveApplication: remoteLog.approveApplication,
  );
  // 退出时清理：flutterHandle.detach(); await remoteLog.close();
}
```

### 3. 核心 API 说明

- **`PocketRemoteLogClient.fromHostConfig(...)`**：解析 `hostConfig.debug`，可传入 `callbackUrlOverride`、`tokenOverride`、`allowPrivateLanOnly`（默认 `true`）、`maxQueueSize`（默认 `500`）、`batchSize`（默认 `20`）、`flushInterval`（默认 `300ms`）。
- **`client.attachFlutter(...)`**：带重入保护（`_inFlutterHook`），防止远程日志自身引发递归打印；调用 `handle.detach()` 可精准恢复原始 handler。
- **`client.attachHostConfig(...)`**：支持幂等调用，不会重复包装 `PocketRemoteLogSink` 或重复注册 `PocketRemoteLogPlugin`。
- **`isPrivateLanHost(host)` / `isAllowedRemoteLogEndpoint(uri)`**：校验 RFC1918 私网 IPv4、回环 `127.0.0.0/8`、链路本地 `169.254.0.0/16`、IPv6 ULA/link-local 与 `.local` / `localhost`。

---

## 五、Guest JS / TS 接入（`@pocket/remote_log`）

### 1. 安装方式

- 从 GitHub Packages 安装：`@pocketflutter/remote_log`
- 或从独立 Release 解压 `js/pocket_remote_log` 并在项目 `package.json` 引用：

```json
{
  "dependencies": {
    "@pocket/remote_log": "file:./vendor/pocket-remote-log/js/pocket_remote_log"
  }
}
```

### 2. 自动接管 `console.*` 与显式打点

```ts
import { installConsoleHook, createRemoteLogger } from "@pocket/remote_log";
import { createHostBridge } from "@pocket/ui/host";

const host = createHostBridge();

// 方式 A：接管 console.debug/log/info/warn/error 与全局 error/unhandledrejection
const hook = installConsoleHook(host, {
  flushIntervalMs: 200,
  batchSize: 20,
});

console.info("Stage ready", { chapter: 1 });
hook.logger.warn("Low disk hint", { tag: "cache" });

// 方式 B：仅使用独立结构化 Logger（不改写全局 console）
const logger = createRemoteLogger(host, { defaultSource: "guest.game" });
logger.error("Texture missing", { data: { key: "bg_01" } });

// 页面卸载或热重启清理：
await hook.flush();
hook.uninstall();
```

> 若 Guest 运行在未启用 `pocket_remote_log` 的正式宿主上，遇到 `capability_unavailable` / `plugin_permission_denied` 时会自动静默停止队列与计时器，不会抛出任何错误影响业务逻辑。

---

## 六、HTTP 协议与安全边界

- **上报端点**：`POST /_pocket_debug/logs`
- **请求头**：
  - `Content-Type: application/json; charset=utf-8`
  - `X-Pocket-Debug-Token: <logToken>`（当向 Studio 自身上报时强制使用恒定时间 `timingSafeEqual` 比对会话令牌）
- **JSON 请求体（Schema v1）**：

```json
{
  "schemaVersion": 1,
  "kind": "pocket-remote-log-batch",
  "projectId": "xingqi",
  "device": { "platform": "android", "name": "Pixel 8", "id": "dev-1" },
  "entries": [
    {
      "ts": "2026-12-03T01:20:00.000Z",
      "level": "warn",
      "source": "guest.console.warn",
      "tag": "console.warn",
      "appId": "xingqi.first-contact",
      "message": "asset fallback triggered",
      "data": { "key": "ui:banner" }
    }
  ]
}
```

- **服务端防护**：
  - 仅接受私网/回环源 IP 请求；
  - 校验合法局域网 `Origin`；
  - 单请求体上限 `64 KiB`、单批最多 `50` 条；
  - 速率限制：每来源 `10s` 内最多 `200` 次请求，超出返回 `429`；
  - 发送端遇到失败自动退避 `3s`，不阻塞主线程渲染与 UI 交互。

---

## 七、常见问题排查（FAQ）

1. **为什么 `host.json` 里没有看到 `debug` 字段？**
   - 检查请求地址是否为 HTTPS 或公网域名（Studio 仅在私网 HTTP origin 注入），以及是否在 Studio 界面手动关闭了「远程调试日志」。
   - 若发布了 COS / Cloudflare，正式线会故意剥离所有 `debug` 字段以保证安全。
2. **为什么 Flutter 端调 `remoteLog.log(...)` 没有发出 HTTP 请求？**
   - 打印 `remoteLog.isActive` 与 `hostConfig.debug?.logCallbackUrl`。若手动传入了公网域名，默认 `allowPrivateLanOnly: true` 会拦截，需检查回调地址是否为局域网 IP（或显式添加 `extraAllowedHosts`）。
3. **Guest 端 `console.log` 没有出现在 Studio，但 `flutter.print` 正常？**
   - 确认宿主使用了 `remoteLog.attachHostConfig(hostConfig)`（或 `attachAppConfig`）而非手动 `PocketHostConfig.fromJson` 后忘记注册 `PocketRemoteLogPlugin` 与 `additionalCapabilities`（`remote_log.write`、`remote_log.batch`）。
   - 同时确认 Guest 构建已包含最新版 `@pocket/remote_log` 并在入口处调用了 `installConsoleHook(host)`。
4. **如何临时把日志导向本地自建脚本或抓包工具？**
   - 在 Studio 远程日志面板将「自定义回调 URL」设为你的本地接收服务 HTTP 地址（如 `http://192.168.50.120:9999/logs`）并保存，真机重新拉取 `latest.json` 后即刻切换目标地址。
