# SDK 发版与 Wiki 同步

[公开手册](manual/Home.md)维护在发布仓的 `docs/manual/`。Web 和 Flutter 正式发版都使用同一份手册。Wiki 在发布后按两条发行线分别生成版本号、下载地址、安装示例和章节链接。

## 发版前核对配置变化

1. 核对待发布 SDK 的公开接口与发布说明。修改字段、默认值、限制、错误码或平台支持时，在发版前将对应说明和可运行示例合入本仓 `main`。仅变更版本时无需手工替换版本号。
   - [项目与构建](manual/Mini-App-Project.md)覆盖 `pocket.json`、`manifest.json`、Worker、资源预算和目标平台。
   - [宿主策略](manual/Mini-App-Host.md)覆盖 `pocket.system.json`、权限、内存、网络、生命周期和更新策略。
   - [存储与签名目录](manual/Mini-App-Storage.md)区分单值、每应用、共享区、签名目录和重启恢复上限。调整配额时同步检查边界写入、失败回滚及冷启动读取。
   - [Studio](manual/Project-and-Studio.md)覆盖环境、预览与发布目标。更新安装步骤时也要核对[首个 App](manual/Install-and-First-App.md)。
2. 保留现有页面文件名，新增页面在 `Home.md` 与 `_Sidebar.md` 使用相对的 `.md` 链接。提交公开材料，避免写入私有仓路径、签名密钥或设备日志。
3. 在 PR 的 **SDK Wiki sync** 检查中查看预览结果。预览会测试版本选择、渲染现有手册并检查链接和直接编辑冲突。它无法从新 SDK 自动推断字段语义，示例的实际行为应由相应 SDK 发版验收覆盖。

## 发版与恢复

- 正常触发 [Web SDK Release](../.github/workflows/web-sdk-release.yml) 或 [Flutter Open SDK Release](../.github/workflows/flutter-open-sdk-release.yml)。两者都会先只读校验手册。关闭 `publish_release` 时不会写入 Wiki。
- 正式发布成功后，独立的 **Publish SDK Wiki** 作业会确认对应版本已经公开。Flutter 还需完成公共镜像发布验证。分别选取最大的稳定 `sdk-vX.Y.Z` 与 `flutter-sdk-vX.Y.Z`，跳过草稿、预发布和其他发行系列。源码证据链接与历史版本说明保留原版本。
- 同步仅暂存手册中列出的页面，保留其他 Wiki 页面。没有差异就不提交。两个 SDK 共用串行发布队列，推送采用普通快进，遇到并发更新会失败并保留对方提交。
- 如 Wiki 同步失败，先确认原 Release 及所需镜像已发布。在 [SDK Wiki sync](https://github.com/PocketFlutter/pocket-releases/actions/workflows/sdk-wiki-sync.yml) 选择 `main`，不勾选 `publish` 先预览，确认后勾选再运行。此操作也适用于单独修订手册，无需重新发布 SDK 或移动标签。
- 遇到直接在 Wiki 修改受管页面的冲突，将变更合回 `docs/manual/`，核对所有受影响页面后，把审核过的 Wiki 完整提交 SHA 写入 [同步基线](../.github/wiki-baseline)，通过 PR 再运行同步。平时无需维护该 SHA，工作流会使用上一次自动同步提交。
