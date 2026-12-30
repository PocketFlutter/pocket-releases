# Pocket SDK 性能优化闭环

适用于 Pocket App、游戏和视觉小说。收到“继续优化”时，先找一条能复现的慢路径，再决定本轮只改变什么。效果以目标运行端上的实测和独立的行为验证为准。Flutter 负责绘制、输入/IME、生命周期与资源及原生能力边界，页面状态、交互和业务调度继续留在 JS。沿用当前 SDK 锁定的 Guest 编译与执行管线。 [能力与平台边界](Capabilities.md)

先用[已发布的 SDK 优化](SDK-Optimizations.md)确认候选版本及生效条件。接手既有 App 或 Game 时，按[旧项目升级与性能优化](Optimize-Existing-Projects.md)分别测量 SDK 替换和应用改造的收益。

## 先建立一份别人能复测的基线

1. **锁定产物和环境。** 记录应用提交、SDK/toolchain 版本、QJBC、PAK 和相关 Worker／独立资源的摘要、设备及系统、宿主和实际后端、构建模式、刷新率、视口与 DPR。约定网络、缓存、预热、温度和电源条件。比较时保持这些条件一致，只允许预先声明的实验变量变化。模拟器 debug、Flutter 真机 profile/release、Studio 预览和正式 Web 各自出结果。
2. **固定操作和采样窗口。** 列出入口、资源集、初始状态、触发动作、采样起止点和预热。首次进入与重复进入分开。至少覆盖与问题相关的持续操作、静止、退后台和恢复。游戏固定场景、输入序列、随机种子和运行长度。做重复样本，交替运行基线 A 与候选 B，报告样本数及波动。
3. **挑出能回答问题的主指标。** 卡顿用相同窗口内的帧耗时分布与超预算帧数，按实际刷新率用 `1000 / Hz` 计算显示周期。必要时分开 Flutter build、raster、总 span，以及 Pocket 帧调用（含 FFI、传输拷贝和 Dart 解码）。`PocketView.showDebugFps` 看 Flutter 帧节奏，`PocketPerformanceSample.fps` 记录活跃窗口的 Guest ticks/s。整视图 build/raster 需要补证据才能归因到某个组件。按源帧起始时间关联动作与延迟送达的 FrameTiming。 [Flutter FPS](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/FLUTTER_FPS.md) · [性能测量记录](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/PERFORMANCE.md)
4. **单独测静止和启动。** 静止观察执行唤醒、桥调用、绘制、CPU 及需要时的设备能耗。按需调度停帧后 HUD 可以保留最后一次有效读数。启动或换场记录到首个有效画面、首次可交互、解码或上传峰值与资源总量。驻留内存、JS 堆和可获取的纹理／GPU 内存分列，并记录多次进出同一场景后的趋势。
5. **基于实测订验收线。** 从基线波动、目标设备档位和用户可感知的需求确定主指标改善幅度、质量和正确性条件，以及冷启动、内存或包体等副指标允许的变化。保留基线原始数据。样本缺失、后端降级、采集窗口无效或没有同条件对照，都需要在结论里写明。

### 用探针和 Web 帧报告找耗时

本页以 Web SDK 0.1.49 和 Flutter Open SDK 0.1.54 为使用基线。以下探针脚本、Web 诊断字段和宿主优化仅在包含相应功能的 SDK 版本中可用。按当前安装版本的脚手架、运行时与 Worker 核对可用项。

支持探针的脚手架会生成 `npm run probe`，用 Pocket SDK 自带的 `pocket_probe` 执行真实 Guest。先按项目规则跑行为检查。排查具体场景时，在 Guest 目录的 CI 中执行下列命令，将视口和点击位置换成实际参数。复杂场景使用项目自己的输入回放，并确认落在同一页面和状态。

```sh
npm run probe
npm run probe -- --width=360 --height=600 --hotspots=60 --tap=180,524
```

- 新版报告先看 `diagnosis.native.peakFrame` 的帧号和同帧耗时，再用 `diagnosis.draw.peakDrawClues` 核对前后变化的绘制对象。Web 优先看 `frameProfile.diagnosis.render` 和 `frameProfile.diagnosis.response`，分别解释最慢推进和最慢排队加推进。只有窗口里出现多次超预算，才记录为多次超限，不能据此断言持续卡顿。
- 从 `nativeTiming.status` 和样本数确认数据可用。对照 JS 执行、布局和 DrawOps 构造等阶段。用 `resource`、`region`、`meanAreaRatio` 和变化次数找大面积变化的图层。矩形面积只用来确定排查顺序。
- Web 重现慢操作后，在帧回调之外读 `(await runtime.stats()).frameProfile`。连续采集至少 120 个成功帧，再比较 `webAdvance`（逻辑和布局）、`text`（字形遮罩）、`webPresent`（生成画面）、`pixelCopy`（像素拷贝）和 `upload`（提交画布）。
- 支持同帧字段的 SDK 可以用 `worstFrame.stagesMs` 解释一次最慢的推进，结合 `overBudgetFrames` 看影响范围。用 `input.worstFrame` 对应排队最久的输入和消费该输入的帧。它只统计引擎队列消费的 Web 移动事件，需另测浏览器回调间隔和输入到可见变化。
- 支持 `frameProfile.input.responseP50Frame` 和 `responseP95Frame` 的 Web SDK 会按最近秩分别给出 P50 和 P95 对应的实际推进帧。只有一个样本时，两项指向同一帧。先核对 `input.sampleCount`，再读各自的帧号、`inputWaitMs`、`totalMs` 和 `stagesMs`。排队从最新一条合并后的移动进入宿主队列开始，到消费它的推进开始为止。`responseMs` 是该帧的等待加推进时间。响应耗时相同时，按帧号升序排列。当前没有已消费样本时返回空值，较早的 SDK 可能省略字段。发布可用性以实际运行时返回和发布说明为准。
- 用相同的真实指针轨迹和画面判据，分别记录输入到首次可见移动、输入到进入目标位置容差的时间。将对应测试轮次与 SDK 的同帧明细对照，分别排查排队和推进内的阶段。若无法关联到同一次输入和输出，只并列报告两组观测。浏览器收到输入前的等待、画布提交后的合成和显示另测。可以比较两版同一指标的 P95。不要用不同阶段的独立分位数做加减来推算整帧耗时或缺测的阶段。
- 字段缺失、样本数为零或探针报告不支持时，记录缺失原因。不要把各阶段的独立 p95 相加。换场景或 DPR 后重新采样。若要保持内容完全一致，固定输入和画质，只更换待测实现。

### 从慢帧定位到具体图层

支持 `frameProfile.diagnosis.overruns` 的 Web SDK 可以区分单次尖峰和反复超预算的工作。部署前检查报告字段，旧运行时和旧 Worker 可能没有该对象。在结束操作后从帧回调外读取一次。

```js
const { frameProfile: p } = await runtime.stats()
const slow = p?.diagnosis?.overruns
if (slow && p.sampleCount) {
  console.table(slow.dominantStageCounts)
  console.log(p.overBudgetFrames, slow.unattributedFrames, slow.repeatedStages)
  console.log(slow.topContributor, slow.message, p.input?.worstResponseFrame)
}
```

- `dominantStageCounts` 只统计超预算帧。计数之和加上 `unattributedFrames` 应等于 `overBudgetFrames`。某个阶段在至少两帧耗时最高才进入 `repeatedStages`，不要求连续。
- `topContributor.totalMs` 是该阶段在全部超预算帧的累计耗时，包含帧预算内那部分。它不等于优化后能节省的时间。若 `other` 居首，先补充宿主计时点。无样本、无超预算和阶段未知须分开处理。
- 如果 `webPresent` 居首，优先使用下方的完整画面对照。只有在允许临时隔离图层来排查原因时，才使用同一引擎和固定输入构建多个独立对照版本。每次只移除一个视觉层，保留模拟、碰撞和输入。完整版本在前后各跑一遍，中间按正、反顺序测各层。只比较相同预热、像素数、推进次数和资源条件下的 `stages.webPresent.meanMs`。
- 通过帧摘要检验对照是否实际改变了画面，并检查每个版本重复回放是否稳定。无差异可能是目标未出现。各层差值不能相加，移除一层可能改变遮挡、批次和缓存。对照包只供临时验证。恢复全部图层后，在原版本和优化版本上重新验证像素、实际输入和帧节奏。

### 在保留全部内容时验证 Web 渲染优化

1. **只更换一个变量。** 固定宿主、QJBC、PAK、独立语音文件、设置、随机种子和输入时钟，只替换 WebAssembly 引擎。两组在同一台 runner、同一浏览器和同一物理背板上运行。不要用降低 DPR、纹理质量、动画频率、弹幕密度或改变拖动倍率来缩短耗时。
2. **把正确性和性能分开测。** 正确性回放每次推进后读取最终合成的完整 RGBA 画面，按次序核对每帧摘要。记录首个差异帧和触发动作。对技能、受击、暂停或恢复等低频事件，另有明确的输入轨迹和状态断言。两边都没触发演出也可能每帧相同。对媒体要检查打包清单的可选能力、真实文件请求和开始播放，再验证退场和操作恢复。手动推进逻辑时间不能证明整段声音按墙钟时间播完。
3. **给每条轨迹单独计时。** 重新挂载并预热，按旧、新、新、旧顺序测量。计时帧内不做像素读回或摘要计算。确保两组统计窗口的首末帧相同，记录整次推进均值与 P95、`webPresent`、超预算次数、WebAssembly 字节数和线性内存容量。对高峰期单列数据。不同轮次的增益不能相加，最终版本必须回到原始参照重新比较。
4. **再看真实输入。** 恢复正常浏览器调度，用真实指针事件测首次可见位移和到达目标位置的延迟，并在窗口缩放后复测。固定步回放记录同步推进调用从进入到返回的经过时间，包含调用内的同步渲染和像素提交。画布提交频率和真实输入到可见变化的延迟需要独立测量。
5. **沿真正的绘制路径检查。** 如果 `webPresent` 仍然占大头，先核对软件渲染器实际取得的像素格式、行跨度和更新矩形。只有紧凑排列的完整 RGBA 缓冲区才能直接按画面坐标寻址。局部区域必须保留原点、步长和裁剪。对于不透明滚动图，验证源像素、宽度和横向映射后才能复用水平结果，纵向行号及整数权重也相同时才能复制最终行。透明精灵应在过滤后判定透明区，保持边缘覆盖、调色、舍入和绘制顺序。

长而细的旋转纯色光条可能只覆盖外接矩形的一小部分。Web 软件绘制可先求每行的精确覆盖跨度，再对跨度内的像素混色。逐像素核对共享边、透明度、裁剪和顶点绕序。分别统计演出主体和等待语音结束时的帧，保留演出的完整时长，再核对操作恢复的时刻。

按事件分段时，先在正确性回放中确认两版一致的起止帧，再用独立 A/B/B/A 计时的原始样本区分事件内外。核对各段样本数之和与全窗一致，并按样本数加权核对全窗均值。各段 P95 从该段原始样本计算。两版只比较对应区间，事件内外的耗时差不能用于图层归因。

用本次推进刚绘出的画面索引标记计时样本。若计时首尾画面为 10 和 20，则 10 次推进分别绘出画面 11 至 20，计时数组第 0 项对应画面 11。若事件在画面 13 首次可见、到画面 17 已退场，则画面 13 至 16 归入事件窗口 `[13, 17)`，共 4 个样本。包括画面 17 在内的其余区间共有 6 个样本。先在正确性回放中确认事件首现和退场的画面，再按同一画面索引划分计时样本，并在计时窗口外核对首尾画面。

正常调度也按旧、新、新、旧测同一组真实输入。保留各轮原始样本，按版本汇总后计算 P95。最近秩法下，8 个样本的 P95 就是最大值，可用 24 次到位观测区分两者。单列滚动全程和最后两秒的提交间隔，计入从窗外跨入窗口的长间隔，并确认松手前画面仍持续提交。公开 P95 与超阈值占比时使用同一批间隔。若 P95 低于 25 ms，超过 25 ms 的间隔占比不得高于 5%。

遇到缓存提速时，同时检查未命中、内容变化、切换关卡及分配失败路径。可按确实重复的采样结果逐页分配，给源图、行数据和元数据设置合并上限。在计时循环外读 `(await runtime.stats()).wasmMemoryBytes`。支持该字段的宿主从当前运行时的线性内存读取容量。旧版本可能省略该字段，读不到时按缺测处理。不要把它当作存活对象大小、进程内存或显存。

### 用独立 CPU 采样定位 Web 绘制热点

若完整画面计时显示 `webPresent` 耗时居首，可在 GitHub Actions 中用 Playwright 另开 Chromium 页面，通过 CDP Profiler 抽样主线程的 WebAssembly 调用栈。用与基准相同的输入、预热和物理背板回放，例如连续推进 120 步，并在采样窗口外核对首尾帧摘要。采样和像素读回各自独立于计时轮，原始调用栈留在临时 runner。

若多个绘制路径共用同一函数，沿调用栈向上找能确认路径的调用者。内联或缺失符号导致无法识别时，保留为未知。样本数是抽样命中次数，实际调用次数和毫秒耗时要分别测量。用样本占比选出下一步要查的路径，再关闭 CPU 采样，重新计时验证实际收益。此流程由项目配置，使用 Chromium 的调试协议。主线程结果只覆盖该线程，Worker 需单独采集。

为每个呈现样本指定一个主分类，含未知在内的分类计数之和须等于呈现样本总数。同一个样本可命中多条调用栈线索，因此线索计数可重叠。细分未知样本时，核对各子类与剩余未知的计数之和等于原未知数。例如纹理采样函数可能被内联到合成函数中，采样函数没有独立记录时，采样工作仍可能包含在合成函数的记录里。

若呈现样本全部未归因，即使汇总计数对得上，也无法排序热点。核对同版 WASM 的符号表与数字函数索引、V8 的 `$` 前缀、Rust v0 和 legacy 符号解码，以及共享函数和内联对调用栈的影响。若验收要求定位热点，将本轮采样判为失败，仍可单独报告已通过的画面检查和独立计时结果。

### 只更换 Guest，验证逻辑和布局优化

固定工具版本、引擎和宿主、素材、配置、语音及输入，只替换 QJBC。核对完整回放的逐帧摘要，再在独立计时轮的窗口边界核对首尾画面。对比同一窗口的 `webAdvance` 均值和 P95，按实测报告 Guest 改动的影响。引擎和宿主在这组对照中是控制条件。

例如，若每帧反复派生显示区域和缩放比例，可以用已有响应式几何信号在实际变化时重算。避免用非响应式全局常量保存视口结果。重放窗口缩放、键盘弹收、安全区变化及折叠状态切换，核对显示边界和触点到内容坐标的映射。

### 如何验证 Canvas 上传优化

固定 WASM 与游戏包，替换实际加载的浏览器宿主。主线程模式只替换 Worker 文件无法验证收益。如果同时替换 WASM 和宿主，只能据此报告组合效果。比较前先核对文件摘要和实际运行线程。

按背板宽 × 高 × 4 计算 RGBA8 每次整帧复制的字节数。浏览器若能直接接收 WASM 像素视图，仍需同步提交 `putImageData`。记录实际命中与回退。检查指针变动、内存增长、画布缩放、半透明像素、色彩空间、浏览器拒绝构造和上传失败后的行为。仅凭画面相同无法确认新路径命中。

在同一窗口比较 `pixelCopy` 与 `upload` 的均值之和，再看整帧均值、整帧 P95、超预算帧数和真实输入延迟。复制下降 0.4 ms 而上传增加 0.3 ms 时，两阶段合起来仅节约 0.1 ms。分阶段 P95 不能相加。若回退时出现重复提交或长期保留已分离的像素缓冲区，先修复再复测。

### 在同一 runner 对照原生 DrawList 复用

修改原生帧事务、布局或 DrawList，或跨 runner 初测触发回退门槛时，在包含此功能的 [Pocket Source CI](https://github.com/PocketFlutter/pocket-releases/actions/workflows/pocket-source-ci.yml) 从 `main` 手动运行。打开 `run_draw_list_benchmark`，用 `source_sha` 指定候选，必要时加 `source_branch`。用 `draw_list_baseline_sha` 指定官方源码 `main` 上与候选不同的祖先提交，才会启用同 runner 配对。

两版 Release 各预热一次，再交替执行 9 组 A/B/B/A 与 B/A/A/B。每版 18 个有效样本，每个样本分别累加 40 次复用与 40 次强制重建的耗时。读取两版复用总耗时的中位数，只有候选同时高出 **25%** 和 **25 µs** 才判为回退。重建中位数用于定位。这个基准经过原生帧事务和 DrawList 传输路径，不经过浏览器光栅化或 Canvas 上传。Web 仍需单独测推进、呈现和真实输入。

### 每轮只改一个可消融因素

先写假设，例如“列表滚动慢来自视口外条目仍在参与布局”。保存 A，在 B 中改一处，再关闭该优化或恢复旧路径复跑（A′）。适合的对照包括固定数据量切换普通列表与窗口列表、固定内容对比矢量绘制模式、固定模型与轨迹比较媒体是否参与当前场景。若 A′ 回不到基线波动范围，先查环境漂移、缓存或输入差异。

验收发布升级时，用新旧两版各自实际发布的整包，在同一宿主环境重放相同输入，沿用逐帧检查和独立计时。分别按字节核对并报告 Guest、WASM、主线程入口脚本与 Worker 脚本是否变化。另列并核对 HTML、配置、资源包、独立音频等内容文件，明确内容一致或有哪些变化。整包差值反映多项变化后的实际表现，单个组件的贡献仍需用单变量对照验证。

历史发布包无法保留时，用锁定的源码版本重建并标明重建产物。为两边记录规范化构建输入摘要，覆盖参与构建的文件内容、锁定依赖、工具链、目标与参数，排除临时路径和构建成品。另按运行时实际加载的文件清单记录 Guest、WASM、主线程入口脚本的字节摘要，使用 Worker 时也记录实际加载的 Worker 脚本摘要。声明的输入相同，重建的 WASM 字节仍可能不同。测试宿主改动时，两边使用同一份 WASM。

可独立构建同一套代码两次，再用相同条件回放，观察构建与执行共同带来的波动。少量同代码对照无法给出置信区间，也无法凭字节差异判定编译原因或证明机器条件相同。用同一轮原始样本分别汇总整帧推进的全窗与事件子区间，正常调度下的真实拖动另行复测。

性能之外单独验证交互和输出。用实际编译的 QJBC + PAK 启动，触发真实输入，观察后续帧、像素或裁剪、焦点、会话状态、媒体事件和资源回收。以复现条件为准选用探针、正常宿主运行及真机测试。对于已接入 Flutter 录制的项目，可用 `PocketRecordingLibrary` 导出事务档案并离线回放以核查执行和帧输出。完整捕获从当前 generation 重挂载开始，录制与 tracing 的额外工作另起测量轮次。回放覆盖档案可见的执行边界，系统键盘、平台媒体、GPU 与功耗各用运行端证据。 [录制与回放](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/RECORDING_REPLAY.md)

## 先动有证据的层

| 现象 | 首轮优先排查 | 独立验收 |
| --- | --- | --- |
| 进入慢、首屏抖动 | 必需资源何时可用，首帧有多少初始化、解码、上传和布局 | 冷启动及首点响应，首屏图文与必要资源可见 |
| 列表拖动或键盘卡顿 | 可见区节点量，更新触及的订阅、滚动裁剪、输入几何及真实 Flutter build/raster | 触摸、滚轮、返回后的偏移，中文组词、选区、键盘开合 |
| 游戏掉帧或输入迟滞 | 模拟、绘制和资源上传分别取样，对齐输入与首个可见响应 | 固定输入后的状态与画面、按住/松开、切后台后清状态 |
| 音画卡顿、换场内存上涨 | 解码、混音、视频首帧、模型更新频率及资源保有者 | 音画同步、遮挡、暂停恢复、重复进出后的驻留趋势 |
| 静止时仍有负载 | 常驻帧回调、轮询、未结束动画或媒体、后台 Worker 往返 | 安静时停止不必要工作，输入、定时器和宿主响应能及时唤醒 |
| 下载或更新偏大 | 拆分 QJBC、PAK、Worker 和独立资源，看实际下载与缓存复用 | 干净安装、从上一版升级、离线资源命中、加载与图像质量 |

### 页面、窗口化列表、Glyph 与 IME

- 普通页面保留 `ScrollablePage` 和框架路由。固定行高长列表考虑 `@pocket/fast/fast` 的 `PocketVirtualList`，从实测调整 `overscan`，同时看可见节点、滚动尖峰、快速拖动露白和行复用。优先让列表拥有该页面的主滚动区域。确实需要同轴嵌套时，补跑边缘、父子滚动、滚轮及触控板，确认偏移传递。 [JS API](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/JS_API.md) · [滚动实现](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/SCROLL_REUSE.md)
- 把高频计数、进度、滚动等订阅收窄到实际消费它们的子树。保留稳定条目身份与资源键，优先删除重复派生状态、重复测量和重复注册。针对动态文本及 Glyph 分别量首批字体页和稳定滚动，观察字体页上传及替换；核查中文、组合字符、emoji、裁剪、主题及密度变化。按目标端及实际字体路径核验支持范围。 [Glyph 与按需调度](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/GLYPH_AND_SCHEDULER_IMPLEMENTATION.md) · [Glyph Run 边界](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/GLYPH_RUN_STUDY.md)
- 保留 `InputField`／`SkinInput` 与系统 IME。键盘导致视口缩小时，验证滚动后的视觉位置、裁剪和可见性，测试首次与重复开合、滚动期间输入、中文组词、选区和返回路由。保护编辑会话身份，优先把几何变动限定为局部更新。保留框架对含文字祖先的变换约束。 [滚动和输入几何](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/SCROLL_REUSE.md) · [交互性能测量](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/PERFORMANCE.md)

### 游戏调度、输入、矢量与纹理

- 活跃战斗或动画保留所需的模拟及帧回调。暂停菜单、静止界面和事件等待期间，移除空转回调，使用框架事件和一次性期限，例如 `after()`。帧率或 simulation tick 频率属于需要单独消融的变量，改 `--tick-hz` 要重验物理、定时、输入响应和确定性。检查恢复后的首帧、长时间等待、异步响应和旧宿主的兼容行为。 [调度实现](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/GLYPH_AND_SCHEDULER_IMPLEMENTATION.md) · [构建参数](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/TOOLING_API.md)
- 从官方输入路径观察真实变化。独立 Web 的宿主选项 `gameInput: true` 启用 Canvas 聚焦及标准映射手柄采样。检查焦点、重复键、死区、失焦、断开、恢复和文本编辑时的隔离。注入输入可验证协议，实体 USB／蓝牙手柄兼容性需要实机。 [游戏输入实现](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/GAME_INPUT_IMPLEMENTATION.md)
- Canvas 或自绘场景优先复用静态几何和资源句柄。若分配、编码或上传实测偏高，保留可复用缓冲，按内容变化更新资源，计入持有者卸载时的释放成本。纹理消融要同时看上传次数、峰值内存、裁剪和显示尺寸。仅在有分配证据时引入有界复用。
- 静态 SVG 可用 `PocketVector` 的 PAK 路径，动态矢量用 `PocketVector`／`PocketPath`。Flutter 的 `PocketView.vectorRenderMode` 默认 `cachedPicture`，也可对照 `directPath` 或 `autoRasterCache`。对同一资源测冷／热、固定与连续变化的尺寸和颜色，同时观察缓存代价。软件 raster 路径会明确拒绝 PVEC 矢量操作，按实际后端记录支持状态并验证视觉结果。矢量模式见 Web SDK 0.1.49 压缩包中的 `docs/SVG_VECTOR_IMPLEMENTATION.md`。 [动态图片资源](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/DYNAMIC_IMAGE_RESOURCES.md)

### 图片、PAK 和持续媒体

- **图片及包体。** 保留原图，按显示用途生成运行版。当前文档所述的 PAK 普通图片编译路径限制尺寸为 2 的幂、每边最多 512 像素。大图缩放与细节浏览检查已有 DeepZoom／TILESET 路径及目标端支持。对未用资源、过大纹理、重复变体、可共享资源逐项消融。分别列 PAK、独立媒体、Worker、QJBC 和下次升级真正下载的字节。资源缩小后同时验清晰度、透明边缘、比例、首次解码和重访。更新差异可查 JS API 的 `diffUpdateManifests`。 [大图实现](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/LARGE_IMAGE_IMPLEMENTATION.md) · [更新 API](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/JS_API.md)
- **音频与视频。** 调整预取或并行播放上限前，先量播放准备、首帧／首声，区分进入和稳定播放。使用目标端已接入的媒体 provider，验证换场停止、暂停恢复、seek、结束事件和失败行为。视频另外检查真实画面、层级裁剪、音画同步。分辨率、编码和预加载各跑单独对照。 [音频](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/VISUAL_NOVEL_AUDIO.md) · [视频](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/VISUAL_NOVEL_VIDEO.md)
- **Live2D。** 锁定模型、动作序列、视口、密度与纹理，区分模型更新、纹理上传和绘制耗时。Web 主线程构建的兼容路径可使用 WebGL2 mesh，运行结果要注明实际后端及何时退回软件 presenter。Web 构建使用有授权的 Cubism Core。以真实动作验表情、遮罩、透明边缘与清理，对不存在或仅部分支持的目标端如实标明。 [Web Live2D](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/WEB_LIVE2D.md) · [Web 构建](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/TOOLING_API.md)

### 桥接、Worker、内存与空闲行为

- 先从现有能力边界统计消息频率、大小、在途请求及端到端延迟，再合并可批处理的低优先级消息，去掉重复的轮询和相同资源传输。高频输入、取消顺序和背压需专项验证。若使用 `createHostBridge` 或文档中的 stream adapter，请沿用有界队列和现有生命周期，测峰值积压、超时、失联及释放。
- App Worker、Dio I/O 与 Web Render Worker 各自配置。只有剖析显示工作能移出关键路径时才实验 Worker。保留同场景主线程对照，并计入消息、传输、队列、启动和关闭成本。独立 Web 默认主线程渲染，可用 `--render-worker`／`--no-render-worker` 对照，核验实际 Worker 已启动且浏览器的 OffscreenCanvas、CSP 和所用媒体路径兼容。 [JS 桥接 API](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/JS_API.md) · [Web Render Worker](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/WEB_RENDER_WORKER.md) · [构建参数](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/TOOLING_API.md)
- 对内存压力重复进入／退出场景，记录峰值、稳定值和回落时间。逐个撤掉预取、缓存、后台动画或保活策略，核查卸载后的资源句柄、订阅和未决任务。若空闲 CPU 或唤醒仍高，再查持续帧回调、媒体和异步轮询。根据指标来源区分堆、进程 RSS、宿主/GPU 资源及设备能耗。 [调度验收](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/GLYPH_AND_SCHEDULER_IMPLEMENTATION.md) · [性能测量边界](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/PERFORMANCE.md)

## 可以复用的公开命令

在带对应脚本的 SDK 根目录执行，替换路径并为每个候选指定独立输出目录。真实宿主构建与设备采样使用项目既有 CI／设备流程。 `verify-page` 运行编译后的行为与布局探针，适合作为补充回归证据。 [工具 API](https://github.com/PocketFlutter/pocket-releases/blob/main/docs/TOOLING_API.md)

```sh
npm run check -- /path/to/project
npm run build:guest -- --project-root=/path/to/project --outdir=/path/to/guest-output
npm run build:web -- --project-root=/path/to/project --outdir=/path/to/web-output
```

使用含 `sdk/pocket.ts` 且已配置 native probe 的源 SDK 时，可从仓库根目录运行以下命令，替换实际路由与目标视口大小。参数见 Web SDK 0.1.49 压缩包中的 `docs/TOOLING_API.md`。

```sh
bun sdk/pocket.ts verify-page /path/to/project --route=/ --width=360 --height=640 --mode=release --json
```

## 何时保留、回滚或结束

重复样本支持净收益，独立行为验收通过，且副指标在本轮约定范围内时保留候选。把改动、资源版本及恢复方式留在一处。收益落在噪声范围或回归超预算时还原，保留双方实测供下一轮选择。达到当前预算、剩余热点的影响很小、缺少目标端证据或需要产品权衡时收束，写清下一轮成立的条件。若仍有明确超预算的热点，继续测下一项可消融因素。

## 给 Agent 的任务示例

- **App 列表滚动时卡顿。** 在同一台设备打开同一批数据，记录快速滚动及打开键盘的基线。先检查视口外条目是否参与布局，再单独比较窗口化列表。复测帧耗时、快速滑动露白、返回后的位置和中文输入。仅在改善超出基线波动且行为通过时保留。
- **Game 暂停时仍有高 CPU。** 固定关卡、输入和暂停时长，先区分游戏 ticker、媒体与 Worker 的工作。只让已证实为空转的 ticker 在暂停时停下，对比空闲唤醒和恢复首帧。复测按键释放、暂停前后状态、固定输入后的画面，以及恢复后的节奏。

```text
场景/用户影响：
版本与条件：SDK、提交/产物摘要、设备/系统、后端/构建、视口/DPR/Hz、网络/温度/缓存
复现输入与采样：步骤或轨迹、冷/热/idle、预热、窗口、每组样本数
主指标与基线：单位、统计量、波动、目标或验收线
单项改动及假设：
A / B / A′：主指标、副指标、波动、原始数据位置
独立正确性：输入 → 实际状态/帧/像素；生命周期、失败、资源释放；通过/失败
证据边界：实际设备/后端；未验证、部分支持或不支持的项
决定：保留/回滚/补测；恢复位置与下一轮触发条件
```
