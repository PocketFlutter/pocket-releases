# Pocket SDK 手册

开发和打包小程序使用 [Pocket Web SDK 0.1.49](https://github.com/PocketFlutter/pocket-releases/releases/tag/sdk-v0.1.49)。嵌入 Flutter 应用使用 [Flutter Open SDK 0.1.54](https://github.com/PocketFlutter/pocket-releases/releases/tag/flutter-sdk-v0.1.54)。两者独立发布，升级 Studio 后仍需单独更新宿主依赖。

**要调整小程序的存储上限？** 先看[存储配额与开发示例](Mini-App-Storage.md)。内置 Flutter 宿主默认每个应用有 1 MiB 私有键值空间，单个 JSON 值最多 64 KiB。运行内存和资源包大小由[宿主运行策略](Mini-App-Host.md)单独控制。

| 我想做什么 | 从这里开始 |
| --- | --- |
| 给 Agent 一个任务，让它正确接入或改造项目 | [Agent 工作指南](Agent-Guide.md) |
| 判断 SDK 有没有某项能力、可以在哪个平台用 | [能力与平台索引](Capabilities.md) |
| 安装 Studio 并创建第一个项目 | [安装与首个 App](Install-and-First-App.md) |
| 管理项目、编辑、预览并组织资源 | [项目与 Studio](Project-and-Studio.md) |
| 配置入口、资源、执行域和 Guest 能力 | [小程序项目与能力声明](Mini-App-Project.md) |
| 配置应用目录、启动方式、内存、网络与权限 | [小程序宿主与运行策略](Mini-App-Host.md) |
| 调整存储上限，排查写入失败或重启后无法读取 | [小程序存储与签名目录](Mini-App-Storage.md) |
| 搭建应用壳、导航、列表、输入和主题 | [UI 与导航](UI-and-Navigation.md) |
| 了解 Guest、资源包、Worker 与运行目标 | [运行时与目标平台](Runtime-and-Targets.md) |
| 接入 Flutter、硬件、权限和系统能力 | [宿主与硬件](Host-and-Hardware.md) |
| 配置屏幕旋转、系统栏、亮度、外链、设备信息与防截屏 | [宿主平台能力指南](Platform-Capabilities.md) |
| 做游戏、视听互动或视觉小说 | [游戏与媒体](Games-and-Media.md) |
| 优化 App 或 Game 并验证改动收益 | [可持续性能优化](Performance-Loop.md) |
| 查询已发布的 SDK 性能改动及生效条件 | [已发布的 SDK 优化](SDK-Optimizations.md) |
| 给旧 App 或 Game 升级 SDK 并逐项优化 | [旧项目升级与性能优化](Optimize-Existing-Projects.md) |
| 部署 Web 或微信产物、发布签名更新 | [部署与更新](Deployment-and-Updates.md) |
| 配置 Layer 1–2 官方依赖热更（与业务更新分离） | [SDK 官方依赖热更配置](Runtime-Deps-Hot-Update.md) |
| 局域网开发时自动回写远程日志回调、实时看 Flutter 与 Guest 日志 | [局域网远程日志调试](LAN-Remote-Log.md) |
| 接入可选原生桥接、嵌入式原生视图、VR 双屏投屏与混合路由 | [原生桥接、VR 投屏与混合路由](Native-Bridge-and-VR-Display.md) |
| 查 API、定位问题、核对版本差异 | [API 与排障](API-and-Troubleshooting.md) |

### 版本与证据

- **Web SDK 已验收**的安装平台是 macOS Apple Silicon 和 Windows x64。项目可生成浏览器产物。其他目标以各章的宿主、运行时和设备证据为准。
- **需要宿主**表示 Guest API 还需要注册对应的 Flutter 插件、Web provider 或平台适配器。实际设备权限仍由终端用户授予。
- **待验证**表示尚缺指定平台、设备或场景的运行结果。需要在该环境复现后更新结论。

[查看所有发行版本](https://github.com/PocketFlutter/pocket-releases/releases) · [查看手册修订记录](https://github.com/PocketFlutter/pocket-releases/wiki/_history)
