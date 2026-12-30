# 小程序存储与第三方签名目录

Flutter Open SDK 0.1.54 的 `PocketSystemHost` 为每个小程序提供默认 **1 MiB 私有 JSON 存储**和 **64 KiB 单值**上限。已审核的 `3p.*` 小程序由签名目录指定私有配额。自建 Flutter 宿主若需要更大容量，可在独立目录创建自己的 `PocketPlatformData`。 [Flutter Open SDK 0.1.54](https://github.com/PocketFlutter/pocket-releases/releases/tag/flutter-sdk-v0.1.54)

> **先确认扩容方式。** 内置宿主没有可写入 `pocket.json` 或 `manifest.json` 的扩容字段。第三方目录的 `storageQuotaBytes` 控制写入，但内置宿主冷启动仍按每个存储区 1 MiB 校验。实际写入超过这个值可能导致整个快照无法加载。需要更大容量时，请看下方独立存储服务的 8 MiB 示例。

| 开发目标 | 修改位置 | 生效范围 |
| --- | --- | --- |
| 让第三方应用从 256 KiB 增至 512 KiB | 签名目录中目标应用的 `storageQuotaBytes` 改为 `524288` | 提交新目录后，该应用的私有存储区 |
| 让自建服务每应用可用 8 MiB | 独立目录的 `PocketPlatformData.openShared(maxAppBytes: 8388608, …)` | 仅该服务，不会更改内置 `platform.storage` |
| 加大 JS 堆或允许更大的 PAK | [宿主运行策略](Mini-App-Host.md)中的 `memory` 与 `memoryLimits` | 运行内存与包加载，持久化额度不变 |

## Guest 的私有与共享存储

将以下片段合并进小程序的 [manifest.json](Mini-App-Project.md)。示例应用依赖读写能力，能在缺少批量操作时继续运行。

```json
{
  "capabilities": {
    "requires": ["platform.storage.get", "platform.storage.set"],
    "optional": ["platform.storage.remove", "platform.storage.keys", "platform.storage.batch"]
  }
}
```

同一 Flutter 进程中，使用同一应用支持目录和同一 app ID 的全屏、嵌入式容器共享数据。多开一个界面不会增加配额。

- 使用现有平台客户端调用 `platform.storage.get(key)`、`set(key, value)`、`remove(key)` 和 `keys()`。每个方法末尾可传可选 `namespace`。缺失键和存入的 JSON `null` 均读出 `null`，需要区分时查 `keys()`。只存 JSON 值，宿主拒绝非有限数字、循环对象和非字符串对象键。
- Guest 声明实际调用的 `platform.storage.*` 能力，宿主按实际授权和调用方身份派发。SystemUI 将请求绑定到调用者的 app ID，Flutter 只从可信 SystemUI 接受 `system.storage.*`，并检查应用注册。Guest 参数没有改 app ID、目录和配额的入口。第三方还须满足签名目录的 `capabilityCeiling` 和有效启动许可。
- 共享区需要可信 SystemUI 策略的 `sharedNamespaces` 与宿主存储注册授权都覆盖该名称，默认空集合。同一存储引擎内，两个应用获准使用同一个 namespace 时读写同一个存储区，该存储区 独立使用引擎 `maxAppBytes`。第三方目录条目没有共享命名空间字段。
- 单值按 JSON 编码后的 UTF-8 字节计数。存储区用量是每项单独编码成 `{"key":value}` 后的 UTF-8 字节之和，包含键及 JSON 语法开销。键最多 256 UTF-8 字节，不能是空字符串、`.`、`..`，也不能含斜杠、反斜杠或控制字符。 [Dart 存储 API](https://github.com/PocketFlutter/pocket-open-sdk/blob/sdk-v0.1.54/sdk/packages/pocket_system/lib/src/pocket_platform_data.dart) · [宿主应用注册](https://github.com/PocketFlutter/pocket-open-sdk/blob/sdk-v0.1.54/sdk/packages/pocket_system/lib/src/pocket_system_host/host_launch_and_catalog.dart)

### 批量写入与图片各有自己的接口

```ts
await platform.storage.batch([
  { type: "set", key: "save.current", value: { chapter: 2 } },
  { type: "remove", key: "save.draft" },
])
```

- Flutter 的 `batch(operations, namespace?)` 在一个私有存储区或一个已授权共享 namespace 内提交，支持至多 256 个互异键的 `set` 或 `remove`，空批次是空操作。宿主检查最终容量后写同目录临时文件，再原子替换快照。验证失败或磁盘提交失败时，整批不生效。请求还受桥接消息大小限制。
- 上述原子性保证只适用于宿主实际执行 `system.storage.batch` 的路径。旧宿主返回 `unsupported`、`unsupported_capability` 或 `unconfigured` 时，JS 客户端会改为逐键操作，失败后尝试恢复旧值。中途退出或恢复失败时，部分变更可能保留。 [Flutter 存储引擎](https://github.com/PocketFlutter/pocket-open-sdk/blob/sdk-v0.1.54/sdk/packages/pocket_system/lib/src/pocket_platform_data/platform_data_engine.dart)
- 缩略图用已授权的 `platform.images.capture/read/list/remove`，在 JSON 存档中只保存图片引用。Flutter 图片仓库单独计费，默认每图 512 KiB、每应用 32 MiB、256 张。删除存档时可按业务引用情况清理图片。 [缩略图接入](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/VISUAL_NOVEL_SLOT_THUMBNAILS.md) · [Flutter 图片仓库](https://github.com/PocketFlutter/pocket-open-sdk/blob/sdk-v0.1.54/sdk/packages/pocket_system/lib/src/pocket_image_store.dart)
- 微信随 Web SDK 0.1.49 交付的适配器使用按 app ID 与 namespace 隔离的微信本地存储，JSON 单值上限 1 MiB，还受微信总量配额。其批量处理写入多键，异常时尝试补偿回滚。验收时分别测试进程退出、写入失败与回滚失败。内置微信适配器没有 `platform.images.*`。 [微信宿主](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/WECHAT_HOST_IMPLEMENTATION.md) · [Web SDK 0.1.49](https://github.com/PocketFlutter/pocket-releases/releases/tag/sdk-v0.1.49)

## 第三方目录签名后才生效

平台目录是一个完整快照。以下字段来自[目录格式](https://github.com/PocketFlutter/pocket-releases/blob/main/.github/contracts/platform/platform-catalog.schema.json)和[应用条目格式](https://github.com/PocketFlutter/pocket-releases/blob/main/.github/contracts/platform/catalog-entry.schema.json)。两份 schema 都禁止额外属性，都没有声明默认值。

| 顶层字段 | 要求 |
| --- | --- |
| `$schema` | 可选字符串。 |
| `schemaVersion` | 必填整数，固定为 `1`。 |
| `epoch` | 必填非负整数。更低的值被拒绝，同值只接受相同 payload。 |
| `issuedAt` | 必填 RFC 3339 日期时间字符串。 |
| `applications` | 必填条目数组。可为空，app ID 不能重复。 |

| 每条应用字段（全部必填） | 要求 |
| --- | --- |
| `appId` | 平台分配的稳定 ID，符合 `^3p\.[A-Za-z0-9][A-Za-z0-9._-]{0,127}$`。 |
| `releaseId` | 非空发布 ID。 |
| `buildNo` | 整数 ≥ 1，用于防降级。 |
| `packageDigest` | 64 个小写十六进制字符，Flutter 挂载时核对签名包清单原始 payload 字节的 SHA-256。 |
| `packageBaseUrl` | `signed-manifest.json`、`bundles/`、`blobs/` 的基地址。生产用 HTTPS，调试 HTTP 须显式获准。 |
| `releaseKeyId` | 根信任策略认证的 Ed25519 发布密钥 ID，符合 `^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$`，授权范围覆盖该 app。 |
| `abi` | 非空，填实际构建产物要求的 QuickJS/Pocket ABI。 |
| `minBuild` | 非负整数。宿主实际下限取 `max(minBuild, buildNo)`。 |
| `capabilityCeiling` | 已审核 HostBridge 能力上限，由非空字符串组成，可为空数组。 |
| `domains` | 已审核 HTTPS 出站来源或域名，由非空字符串组成，可为空数组。 |
| `storageQuotaBytes` | 非负整数字节数。必填，`0` 表示零容量。仅作用于私有存储区。 |
| `trustTier` | 固定为 `"third-party"`。 |
| `env` | 非空环境名，须匹配宿主设置。宿主的默认环境为 `prod`。 |
| `channel` | 非空渠道名，须匹配宿主设置。宿主的默认渠道为 `stable`。 |

例如已接入的小程序 `3p.example.notes` 需要 **512 KiB**，平台发布方在该条目设置 `"storageQuotaBytes": 524288`，保留完整快照中的其他条目和字段。按以下步骤更新。 [目录模型与校验](https://github.com/PocketFlutter/pocket-open-sdk/blob/sdk-v0.1.54/sdk/packages/pocket_updates/lib/src/pocket_platform_catalog.dart) · [Flutter 目录接入](https://github.com/PocketFlutter/pocket-open-sdk/blob/sdk-v0.1.54/sdk/packages/pocket_system/lib/src/pocket_system_host/host_platform_catalog.dart)

1. 读取当前已接受的快照，修改目标字段，把 `epoch` 增至大于当前已接受值并刷新 `issuedAt`。改动配额本身不要求重打 Guest 包，已有包的 digest、ABI 和发布 ID 仍须准确匹配。
2. 在有签名授权的发布环境中使用 SDK 源码工具重新签名。同一个 envelope 的 `keyId` 标识经信任策略认证且覆盖目录签名范围的发布密钥，`payload` 为原始 UTF-8 JSON 字节的 Base64，`signature` 为这些字节的 64 字节 Ed25519 签名再经 Base64。三个字段均必填，无默认值。签名后保持 payload 字节一致。
3. 发布新 envelope，通过可信 SystemUI 的目录控制器把整个 envelope 文件字节做 Base64，调用 `system.catalog.platformCommit({ envelope })`。核对返回的 epoch、app ID 与目标环境。第三方启动仍需与新目录匹配的有效许可。旧 epoch 返回 `platform_catalog_epoch_rollback`，相同 epoch 的不同内容或环境渠道冲突返回 `platform_catalog_conflict`。

```sh
bun sdk/scripts/platform_sign.ts --mode=catalog --in catalog.json --out catalog.signed.json --key /secure/path/platform-release-key.json
```

## 自建 Flutter 存储可配置 8 MiB

内置 `PocketSystemHost` 打开 Flutter Application Support 下的 `pocket-platform-data`，以默认参数创建共享租约。其文件名是 `pocket_platform_data.json`。目录级 `maxAppBytes` 默认 1,048,576，`maxValueBytes` 默认 65,536。目录下每个私有或共享存储区在冷启动解码时都检查这两个上限。单应用 `quotaBytes` 只在注册后的私有写入与批量提交路径使用。因此将目录条目的 `storageQuotaBytes` 设得大于 1 MiB 后，同次会话内能写超默认目录上限，但重启读取文件时会得到 `storage_corrupt`。将配额降至现有用量之下也不会自动删除现有记录。 [内置宿主打开路径](https://github.com/PocketFlutter/pocket-open-sdk/blob/sdk-v0.1.54/sdk/packages/pocket_system/lib/src/pocket_system_host/host_media_and_storage.dart) · [冷启动解码](https://github.com/PocketFlutter/pocket-open-sdk/blob/sdk-v0.1.54/sdk/packages/pocket_system/lib/src/pocket_platform_data/platform_data_engine.dart)

自建 Dart 服务需要 8 MiB 时，用自己的 Application Support 子目录。一条租约内先注册 app ID 再读写。省略 `quotaBytes` 使用目录上限，省略 `sharedNamespaces` 默认无共享授权。需要给其中一个应用单独设较小的额度时，可在注册时传入 `quotaBytes: 2 * 1024 * 1024`，将其私有区限制为 2 MiB。同一规范化目录的租约共享引擎和写队列，各自注册应用和 ACL。并行租约用不同上限打开同一目录会返回 `registration_conflict`。此服务通过自建宿主的受信能力边界接入，内置 System Host 继续使用自身目录。 [Dart 公共 API](https://github.com/PocketFlutter/pocket-open-sdk/blob/sdk-v0.1.54/sdk/packages/pocket_system/lib/src/pocket_platform_data.dart)

```dart
import 'dart:io';
import 'package:pocket_system/pocket_system.dart';

Future<void> saveDraft(Directory appSupport) async {
  const capacity = 8 * 1024 * 1024;
  final data = await PocketPlatformData.openShared(
    directory: Directory(
      '${appSupport.path}${Platform.pathSeparator}my-app-storage-8m',
    ),
    maxAppBytes: capacity,
    maxValueBytes: 64 * 1024,
  );
  try {
    data.registerApp('com.example.notes');
    await data.write('com.example.notes', 'draft', {'text': 'hello'});
  } finally {
    await data.close();
  }
}
```

已有数据需要迁移时，先备份宿主文件，在仍能通过完整性检查的存储环境中按应用和命名空间导出、校验，再写入新目录和重启复核。遇到 `storage_corrupt` 保留原件，通过可信宿主工具恢复或迁移，避免用空库覆盖数据。

## 边界验收和错误处理

| 场景 | 操作与预期 |
| --- | --- |
| 精确单值边界 | 空库写入 65,534 个 ASCII `x` 组成的 JSON 字符串，含双引号为 65,536 字节，应成功。多加一个字符应报 `value_too_large`，重新读取应仍为原值。另用包含中文与转义字符的值核对 UTF-8 计数。 |
| 第三方 512 KiB | 使用已提交的新目录和有效许可，私有空存储区用键 `k0` 到 `k7` 逐次写入各 65,527 个 ASCII `x`。每项形如 `{"k0":"…"}`，其 JSON 为 65,536 字节，八项恰好 524,288 字节。新增任一键应报 `quota_exceeded`。结束进程后重新启动，核对八项原值。 |
| 冷启动和共享权限 | 在隔离测试宿主中通过更大的注册配额写入超过目录默认 1 MiB 的存储区，关掉进程后按默认上限启动，预期 `storage_corrupt`。用独立 8 MiB 目录重复写入和重载，应成功。另用两个应用核对私有键隔离、同名授权共享区可见、撤掉一方授权后返回 `shared_namespace_denied`。 |
| 批量提交 | 在配额边缘用一次批量删除旧键并写新键，最终用量符合配额应成功。再提交含重复键、超量值或超配额的批次，检查原值在当前会话和重启后均未变化。用超过 256 项的批次验证数量拒绝。 |
| 签名与目录回滚 | 提交已签名 epoch N，原样重提应成功。改 payload 后沿用签名应验签失败。用授权密钥签同 epoch 的不同 payload 应冲突，已签名 N−1 应回滚拒绝。提交 N+1 的 512 KiB 快照并取得新许可后重做配额验收。 |

对 `quota_exceeded` 可提示删除旧记录或缩小存档。对无权限、签名或 epoch 错误修正宿主授权或发布物。对 `storage_unavailable` 先排查宿主目录和磁盘，再确认原状态后重试。对 `app_not_registered` 检查注册与启动顺序。对批量入参错误修正操作，避免用重试掩盖格式问题。
