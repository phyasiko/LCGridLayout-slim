# LCGridLayout 0.0.7 开发说明

当前基于 vaeann `c13f20e` / `v0.0.2-beta02`。历史方案与改动记录见 [FORK.md](FORK.md)。

## 构建与验收

```bash
python3 scripts/lint.py
python3 scripts/test_regressions.py
python3 scripts/test_haptics.py
python3 scripts/test_spaces.py
python3 scripts/test_icon_cache.py
bash scripts/build.sh
```

BUILD VERIFIED 才算构建通过；每次对外发布递增 VERSION，保留已有版本产物。没有真机结果不得声称 UI、振动或冷启动性能通过。设备清单见 TESTING.md。

## 结构与边界

两个 Objective-C 编译单元编进同一 dylib：`Sources/LCGridLayout.m`（C 工具函数、LGHaptics、LGEntry、LGPassView、LGCell、LGGridController）与 `ThirdParty/LCSwitcher/LCSwitcher.m`（MIT，oilycn/LCSwitcher：`LCSwitcherBeadView`、`LCSwitcherDrawerView`、`LCSwitcherOverlayController`、`LCSwitcher` 单例与 `LCSwitcherSettingsViewController`）。不引入其他第三方依赖，不改宿主 IPA。

跨单元协议：共享 `NSUserDefaults` 键 `LCGridLayout.*`（含 `LCGridLayout.nativeMode`，缺省为网格）与三条普通 C 字符串常量通知 `LGModeWillChangeNotification` / `LGModeDidChangeNotification` / `LGSharedSettingsDidChangeNotification`。两个编译单元不互相引用 C 符号/类实现：LCSwitcher 在 `ThirdParty/LCSwitcher/LCSwitcher.m` 用同名字面量 `static NSString *const` 重定义通知名（`LCGridMode*`/`LCGridSharedSettingsDidChangeNotification`）后 post，网格侧在 `LGInitialize` 的 `addObserverForName:` 观察并调用 `lgApplySharedNativeMode` / `lgApplySharedSettings`；`LCSwitcher`/`LCSwitcherAppInfo` 类由网格侧用 `NSClassFromString` 运行时查找，编译期不需要头文件相互可见。

已有 hook：UIViewController 的 viewWillAppear:/viewDidLayoutSubviews；SwiftUI.UIKitTabBarController 的两个 selected setter。0.0.4 新增 LCAppInfo.displayName / iconIsDarkIcon: 两个经过参数数量和类型检查的 getter hook；链式保留原 IMP，缺接口时只降级原生同步。宿主门禁仍 >= 3.8.0，未知界面不得任意覆盖；LGPassView 命中自身时继续穿透。

构造函数同步准备状态并安装回调，LGMountOverlay 在页面首帧前尽早挂载并同步布局；0.1 秒轮询和 16ms/1.6 秒启动 burst 兜底。不要把“挂载日志耗时”当作屏幕可交互的端到端启动耗时。

## 主要入口

| 功能 | 代码入口 |
|---|---|
| 图标大小 | LGClampedIconScale / LGIconSide；LGCell.layoutSubviews；sizeForItemAtIndexPath；updateIconLayout |
| 网格状态设置（整合到 LCSwitcher） | LCSwitcherSettingsViewController 的「网格状态」节：handleLayoutColumnsChanged:/handleLayoutIconScaleChanged:/handleLayoutAppearanceChanged:/handleLayoutShowNamesChanged:/handleLayoutCompactTopChanged:/saveGridBackground:；写 LCGridLayout.* 键并发 LGSharedSettingsDidChangeNotification |
| 外观应用 | LGPreferredAppearance / applyAppearance；控制器 overrideUserInterfaceStyle，不改 window 或宿主 |
| 单应用定制 | LGCustomizationKey / LGCustomization / LGSaveCustomization；renameEntry、saveCustomIcon、resetCustomization |
| 相册流程 | chooseImageForEntry:retries:（自定义图标）；背景图由 LCSwitcher 的 presentGridBackgroundPicker / picker:didFinishPicking: 写入 Library/Application Support/LCGridLayout/background.jpg（LGBackgroundPath） |
| 最终图标与补全 | LGRenderedIconCache / LGIconResourceRevision / configureIconForEntry；requestIconForEntry → scheduleNextIcon → generateIconForEntry；按需生成、按 key 丢弃旧回调 |
| 触觉请求与诊断 | LGHaptics / LGInteractionFeedback；懒加载保留的 Core Haptics、绑定视图的 UIKit 回退、设置双测试入口 |
| 原生同步 | LGNativeCustomization / LGNativeCustomizationKey / LGInstallNativeCustomizationHooks；实际 Info.plist 身份校验，每个定制对象路径只读一次 |
| 多空间 | LGNormalizeSpaces / LGMoveSpaceApp / LGTransferSpaceApp；rebuildSpaces / updateVisibleSpaces / spaceDragTick / finishSpaceDragCancelled: |
| 冷启动模式 | LGSessionNativeMode，仅进程内变量；启动移除旧 LCGridLayout.nativeList 偏好 |

## 持久化

标准 NSUserDefaults：

- LCGridLayout.spaces：按左→右保存 `{id, apps}` 字典数组，apps 使用 LGCustomizationKey；主空间 ID 恒为 home，其他为 UUID。最多左 2 + 主 + 右 2；不保存当前页，进程内用 LGSessionSpaceID。
- LCGridLayout.columns：4/5；LCGridLayout.showNames：名称显隐。
- LCGridLayout.compactTop：顶部间距；LCGridLayout.order：文件夹顺序。
- LCGridLayout.iconScale：默认 1，范围 0.75–1.25，滑条中点为 1。
- LCGridLayout.appearance：0 跟随系统、1 浅色、2 深色，非法值回退系统。
- LCGridLayout.customizations：按 local/shared、bundle id、folder 组合标识，记录可选 name 和 icon 文件名。绝不能写到 Info.plist 或改变启动 folder/container。
- LCGridLayout.nativeMode：YES=原生列表、NO=网格；键缺失时默认网格。由 LCSwitcher 底部模式键写入并通知网格即时应用。
- 旧 LCGridLayout.titleX / titleFont 已不再写入，旧键留在用户偏好中不影响运行。

文件：Library/Application Support/LCGridLayout/background.jpg；Icons/<随机 UUID>.png 为 512px 自定义图标。只允许该目录中的单层 PNG 文件名。原子写入新图标后更新映射，再清旧文件；恢复一项时保留另一项；从网格卸载时清理对应定制。

可丢弃缓存：Library/Caches/LCGridLayout/RenderedIcons-v1/<SHA256>.png，只包含最终渲染图；不保存自定义源图的额外副本。串行后台队列处理 ImageIO 编码、原子写入和容量清理（512 个文件 / 64MiB）。系统可清理该目录，届时按需重新生成。

## 交互与性能约束

- 所有 UI 在主线程；没有把 UIKit 图标生成器挪到后台。每个图标请求完成后延迟 16ms 再处理下一项，避免同一时刻提交全部应用。NSCache countLimit=150、totalCostLimit=32MB，按解码像素估算成本。
- 图标基准手机 64pt、iPad 76pt，最大不超过 cellWidth-8；名称行与 cell 高度同步变化。缓存中没有尺寸维度，拖动大小滑条不重建图标。
- 缓存 key 包含稳定应用身份、图标版本/资源元数据指纹、有效外观、屏幕尺度、渲染版本/参数、LC/iOS 环境及自定义文件名/指纹；生成前后均校验当前 key。大小滑条改变视图尺寸，不改变源图渲染参数。
- 长按只在菜单实际准备展示、成功开始空间拖动、设置长按识别时请求振动；不要每次 Changed 都振动。系统振动设置与硬件能力由用户控制。
- 自定义名称只影响展示和默认名称排序，启动仍使用原 folder/container。图片只保存在插件目录，默认中心裁切，不增加第三方裁图依赖。

## 测试说明

scripts/test_regressions.py 从源文件提取实际函数及原生 hook，用 macOS Foundation、内存 defaults 和假的 LCAppInfo/UIImage 测试几何、时序、外观、定制隔离、ABI 检查、原生恢复/失图回退/不写应用包。scripts/test_haptics.py 提取真实 LGHaptics 类，通过 API 测试替身检查异步启动、合并、中断重启、错误回退、前台和过期保护。scripts/test_spaces.py 提取真实空间函数，验证归一化、迁移、左右上限、跨页移动、延后空页删除、取消快照、隐藏/安装/卸载、损坏数据修复，并跑 20,000 次随机移动及 plist 往返。以上均不验证 iOS UI 或实际硬件。

本地可额外运行 clang 静态分析（目标 arm64-apple-ios15.0、iPhoneOS SDK、ARC、blocks）。行为变化同时更新 README、INSTALL、TESTING 和 FORK。新增日志不要输出应用名、bundle id、容器路径或用户输入的名称。

scripts/test_icon_cache.py 使用真实 Foundation/ImageIO 执行提取的缓存类、文件指纹与绑定/生成方法；UIKit 为替身，所有文件在临时目录。覆盖 PNG 透明像素往返、全新内存/entry 的磁盘命中且不再生成、共享内存、深浅/尺度/版本隔离、损坏回退、换图/恢复/丢图、渲染失败与过期请求、容量及目录边界，不验证设备像素或动画。

## 0.0.6 实现注意事项

- 删除 LGFastIcon 路径。首次显示仅可使用自定义图、已完成的内存/磁盘图或中性占位，不能先取未经主题处理的包 PNG。原生 LCAppIconLight/Dark.png 可能由 hasBorder:YES 生成，网格保持 NO，不能共用。
- LGEntry 懒计算资源指纹，仅对需要显示的应用扫描根目录图标资源、Info.plist 中的图标声明以及 .icon 包的叶文件元数据；不读取 Assets.car 全量内容。不把 LC 自产图标/LCAppInfo.plist 或非图标 Info 字段变更作为失效依据。
- 附着 window 后解析有效外观；主队列生成前用 performAsCurrentTraitCollection 显式设置 traits。主题变化只重新绑定可见图标，不全表 reload；原图保留到新图就绪，换图使用真正 cross-dissolve，重用取消旧动画。
- NSCache 是进程共享的。磁盘只接受 64 位十六进制文件名、完整 PNG、单边 <=1024px、文件 <=4MiB；ImageIO 解码后按像素计内存成本。自定义图仍来自已有 Application Support 文件。
- 每个排队请求重新查当前 entry、可见 cell 的期望 key、图标资源及外观。生成失败保持已有图/占位并抑制循环重试，下拉刷新可重试；换图/恢复自然更换 key，不能全局清空正确图。
- 不改变首帧挂载、轮询或 hook 范围；没有同步生成全库。首屏按需读小 PNG 仍有 IO/解码成本；首次无缓存要逐项生成，不承诺所有情形零过渡或端到端性能已验证。

## 0.0.4 实现注意事项

- Core Haptics 引擎与播放器保留到进程结束，懒加载避免增加冷启动初始化；playsHapticsOnly/autoShutdownEnabled 在启动前设置。不调用 AVAudioSession.setCategory，也不使用未公开的振动 ID。系统回调切回主队列管理状态；重置后丢弃播放器，下次交互重建；超过 0.5 秒或离开前台的待发脉冲丢弃。
- UIKit 回退生成器按视图关联保留；iOS 17.5+ 使用 feedbackGeneratorWithStyle:forView:，旧系统用 initWithStyle:。两种触觉 API 成功都不能证明物理输出。
- 原生 getter 只查询已定制的安装目录；为兼容 Use LC Bundle ID，身份从实际 Info.plist 读取并按对象路径缓存。原始 cachedIcon 不改，动态色内存缓存按自定义图片变更失效；图片另外用最多 32MB 的 NSCache 保存。文件损坏/缺失回退原 IMP。
- 不强制刷新 SwiftUI 已创建模型，修改后给一次重启刷新提示。原生 name getter 会影响所有读取它的宿主展示，包括搜索/部分 JIT 提示；禁止 URL 参数分隔字符防止宿主未转义路径被破坏。既有不兼容名称只保留网格显示。
- 核对的 LC 源码：LiveContainer/LiveContainer b0f53e8934df325970e9b6ff52932a43b585c424；这不是对用户“最新版”二进制的等价验证。

## 0.0.5 实现注意事项

- 单个水平分页 UIScrollView，内部各空间一个纵向 UICollectionView；self.collection 始终表示当前空间。数据源必须调用 entriesForCollection:，不存在搜索伪空间和全局 filtered 列表。
- normalized spaces 是不可变快照，模型函数只返回新数组。拖动前保留完整快照，跨页期间允许临时空页；松手 normalize + saveOrder，一次保存空间及全部页的扁平顺序。取消恢复快照，不持久化中间状态。主空间从不删除。
- refresh 读取 LGReadApps(YES) 构建完整身份集合，再构建可见 entries（不含隐藏应用）。隐藏应用仍在 knownKeys，不能因为不可见而删除其空间。
- 仅与 pager.bounds 相交的页加入 loadedSpaces，其余数据源返回 0 个单元格。卸载离屏单元格时暂存纵向偏移，回页时恢复。数据变更先 reload 发布计数，再改页框/偏移，避免 UIKit 取旧索引。
- 长按菜单保留原有 0.3s 识别 / 0.35s 停留逻辑；移动 >6pt 开始快照拖动。取消 UICollectionView 内置单页 interactive movement，统一由 spaceDragTick 操作空间模型，避免跨 collection 时丢失手势。
- 快照跟随每次触摸；重排、边缘检测及纵向自动滚动最多 20Hz，timer 放 common modes。水平边缘 28pt，停留 0.55s 翻页；使用 UIScrollView 动画完成回调控制下一次重排，1s 超时对齐恢复。上下边缘 36pt，每 tick 滚动 12pt。
- 拖动中的空页不删除；已有长页落位选择手指附近单元格，避免跨页后直接落到不可见的末尾。切后台、模式/标签、尺寸变化或落到网格外时取消并还原。
- 不增加 hooks，不改启动 URL、容器、原生名称图标接口或触觉实现。页面切换本身不额外发振动。不要宣称真机翻页、自动滚动或冷启动性能通过，直到有真实观察。
