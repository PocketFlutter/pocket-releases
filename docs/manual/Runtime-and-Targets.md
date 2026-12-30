# 运行时与目标平台

Pocket 用固定版本的编译器把 JS/TSX Guest 编译为 QuickJS 字节码。Guest 管业务 UI、状态和路由。宿主接入渲染表面、输入、生命周期、资源和获准的能力。Browser 与 Flutter 各自承载这套运行时。

## 生成 Guest 与目标产物

以下命令在独立 Web SDK 安装目录执行。项目目录须包含 `pocket.json`、`manifest.json` 和项目入口。

```sh
npm run build:guest -- --project-root=/path/to/app --outdir=/path/to/output/guest
npm run build:web -- --project-root=/path/to/app --outdir=/path/to/output/web
```

`build:guest` 生成 `app.qjbc`、`app.bytecode.json`、`app.pak` 和编译出的 `app.js`。QJBC 受运行时 ABI 校验，PAK 提供打包资源。部署时使用同次构建的对应产物。Flutter 专用构建另从项目的 `manifest.json` 准备宿主侧 `guest-manifest.json`。Web 构建生成 JS 宿主和 `engine/pocketjs.wasm`。确认宿主加载 QJBC 和 PAK 后，通过一次真实输入验证下一帧。

| 目标 | 运行与验收边界 |
| --- | --- |
| Studio / 独立开发工具 | Web SDK 0.1.49 的预编译安装包覆盖 macOS Apple Silicon 与 Windows x64。使用 Studio Preview 验证 Guest 和输入。 |
| 浏览器 | Wasm 运行时与 Canvas 宿主。按 SDK 版本核对下文的 GPU 后端与回退条件，并用目标浏览器检查指针、尺寸变化、IME、可见性及注册的 provider。开发工具安装平台与浏览器运行环境各自核对。 |
| Flutter | Flutter Open SDK 0.1.54 提供 Android arm64、iOS 15+ arm64（真机与模拟器）、macOS 12+ arm64、Windows x64 和 Linux x64 预编译运行时。按目标平台验证 FFI、IME、实际插件与权限。[Flutter Open SDK 0.1.54](https://github.com/PocketFlutter/pocket-releases/releases/tag/flutter-sdk-v0.1.54) |
| 微信小程序 | 专用 WXWebAssembly/Canvas2D 适配器可构建单 Guest 或声明 `pocket.system.json` 的 System 应用。构建器会拒绝带 `domains.worker` 的 Guest。开发者工具与真机验证见[部署与更新](Deployment-and-Updates.md)。 |

## 浏览器 GPU 渲染

以下配置适用于 Web SDK 0.1.55 的通用浏览器宿主。使用其他版本时，请查阅已安装 SDK 的随包文档。Web 构建默认自动选择后端，顺序为 WebGPU、WebGL2、Canvas2D。可用的 GPU 后端会直接绘制其支持的 DrawList 帧。GPU 不可用时，Wasm 光栅化的帧经 Canvas2D 呈现。GPU 已启用时，遇到后端不支持的绘制操作也会用 Wasm 光栅化该帧，再通过当前呈现器输出。

用同一 Guest、Wasm 和 SDK 宿主构建对照组时，可显式选择 Canvas2D。

```sh
npm run build:web -- --project-root=/path/to/app --outdir=/path/to/output/canvas2d --gpu-backend=canvas2d
```

- `--gpu-backend=webgpu|webgl2|canvas2d|auto` 选择首选后端，`webgpu` 可继续回退到 WebGL2 和 Canvas2D，`webgl2` 可回退到 Canvas2D。浏览器及其设备必须能创建和使用相应的 GPU 上下文。
- `--no-gpu-draw-list` 关闭 DrawList 直绘，保留所选后端用于呈现 Wasm 光栅化的帧。显式 `--gpu-draw-list` 要求匹配的 Web 引擎，不能与 `--gpu-backend=canvas2d` 一起使用。自动模式遇到缺少 DrawList ABI 的旧引擎时会改用 Wasm 光栅化。
- 自定义宿主可向 `PocketWebRuntime` 传入对应的 `gpuBackend` 和 `gpuDrawList` 选项。用 `(await runtime.stats()).gpuBackend` 核对实际后端，用 `lastDrawPath` 查看最近一次 DrawList 尝试是 `gpu-drawlist` 还是 `fallback-presenter`。在一段固定操作前后各读取一次 `(await runtime.stats()).gpuDrawList?.stats`，用 `gpuFrames` 增量除以 `gpuFrames` 与 `fallbackFrames` 的增量之和，得到这段操作的 DrawList 命中率。以目标浏览器复测真实画面、缩放、输入及 GPU 不可用的场景。
- 通用 Web GPU 选项适用于主线程和受支持的 Web 渲染 Worker。主线程的 Live2D WebGL2 叠层需要 Canvas2D 宿主。Studio 的原生 Guest 预览、Flutter 和微信小程序有各自的呈现路径。

## Worker 与宿主能力

- **应用 Worker**用于网络和可证实需要隔离的计算。配置 `worker.ts`、`pocket.json` 的 `domains.worker` 和固定方向、大小、容量的通道，并声明 `runtime.worker` 及实际能力。构建会产生 Worker QJBC、元数据和准入描述。UI 通过 `worker.channel()` 收发记录，Worker 使用 `io.channel()` 和对应 IO 节点。
- **Worker HTTP**还要求 `net.http`、`http` IO 节点以及宿主授权的确切来源。Web 构建可传 `--worker-http-origin=https://api.example.com`，Flutter 用 `PocketAppConfig.workerHttpOrigins`。验收成功响应、拒绝、取消、隐藏与恢复。Dio 插件保留其自身的 `dio.request` 与授权规则。
- **Web 渲染 Worker**是独立的渲染选项。默认主线程，`--render-worker` 可打包渲染 Worker，目标浏览器还要支持 `OffscreenCanvas` 及相应 CSP。基于目标设备的实测决定是否开启。

参阅[宿主与硬件](Host-and-Hardware.md)确认能力授权与设备边界。
