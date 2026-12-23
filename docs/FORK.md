# 本仓库相对上游的改动

AGPL-3.0 第 5(a) 条要求衍生作品标注修改并给出日期。以下是本 fork 相对
[Kan9e/LCGridLayout](https://github.com/Kan9e/LCGridLayout) 的**全部**差异。

同步上游时不要删除本文件，也不要删掉 `.github/upstream-state.json`。

## 1.1 — 整合 LCSwitcher 侧边栏、移除卡片切换器与边框按钮（2026-12-23）

将 MIT 许可的 [oilycn/LCSwitcher](https://github.com/oilycn/LCSwitcher)（Copyright (c) 2026 Oily / Gnoix）并入
同一 dylib：`ThirdParty/LCSwitcher/LCSwitcher.{h,m}`（保持 MIT，许可见 `LICENSE`），与 `Sources/LCGridLayout.m`
一起由 `scripts/build.sh` 编译；lint 与 CI 关键文件/路径同步。

- **右侧内滑呼出侧边栏**：屏幕右侧向内滑动（或微珠）打开 LCSwitcher 抽屉，单列卡片列表展示应用；
  长按卡片可关闭对应运行中的任务，修复多任务形态下侧边栏关不掉窗口的问题（统一走
  `DecoratedAppSceneViewController -closeWindow`，并纳入 `windowHostingView.subviews`）。
- **底部按钮改造**：删除 LCSwitcher 底部「画中画/悬浮窗」按钮及全部 PiP 功能；改为「切换原生列表 /
  网格状态」键：单击切换，长按打开网格设置。按钮写入/读取共享键 `LCGridLayout.nativeMode`（缺省为网格），
  发 `LGModeDidChangeNotification` / `LGSharedSettingsDidChangeNotification`，网格侧在 `LGInitialize` 观察并即时应用。
- **网格设置整合到 LCSwitcher 设置页**：`LCSwitcherSettingsViewController` 改为 3 节（手势与液态边框 /
  网格状态 / 单开模式）；“网格状态”含列数、图标大小、外观、显示应用名称、顶部间距、背景图片，与
  `LCGridLayout` 共用 `LCGridLayout.*` 键并双向联动。
- **删除多任务卡片式切换器**：整个 `LCTaskSwitcherViewController` / 卡片窗口 / Dock / `switcherForm` 配置与
  设置行移除；抽屉列表固定单列 `createGlassListRowWithApp:`。
- **删除右上角边框设置**：注入到 LiveContainer 多任务管理界面导航栏右上角的“边框设置” `UIBarButtonItem`
  及其挂载、定时同步代码全部移除。
- **删除旧网格设置面板与自绘标题**：移除 `LGSheetController`、`LGSheetAction`、`showSettings`、背景选择/
  导出日志等旧入口与 `titleLabel`/`inlineTitleLabel`/`lgNativeLargeTitle`/`lgNativeTitleFrame`/
  `lgUpdateTitleCollapse` 标题系统；`lgLayoutContentWithWidth:` 顶部留白为 `top + 6`。插件仅保留既有的 UIKit 外观/标签切换 hook 与 LC getter hook。

## 1.1 — 整合 LCSwitcher 并更名 LC Launcher（2026-12-23）

- 产物 dylib 更名为 `LC Launcher.dylib`（`scripts/build.sh`、`.github/workflows/build.yml`、
  `scripts/render_release_notes.py` 与文档同步）；`install_name` 为 `@rpath/LC Launcher.dylib`，
  `dist/latest.dylib` 作为最新产物软链。
- 把 MIT 许可的 [oilycn/LCSwitcher](https://github.com/oilycn/LCSwitcher)（Copyright (c) 2026 Oily / Gnoix）
  作为第二个编译单元合入同一 dylib：屏幕右侧内滑呼出侧边栏；去掉底部画中画/悬浮窗按钮，
  改为「原生列表 / 网格状态」切换键（单击切换、长按打开设置）；网格状态设置并入
  LCSwitcher 设置页的「网格状态」节，与 `LCGridLayout.*` 偏好键双向实时联动。
- 删除 LCSwitcher 自带的多任务卡片式切换器、Dock、切换按钮与设置项，保留侧边栏单列卡片列表
  和卡片长按关闭进程；删除注入到多任务管理界面右上角的「边框设置」导航按钮；
  删除 PiP / 悬浮窗相关代码；修复多任务形态下无法关闭正在运行窗口的问题。
- 网格侧删除旧的 `LGSheetController` 设置面板与自绘大标题/内联标题系统，`LGTitleX`/`LGTitleFont`
  不再写入；网格顶部留白改为固定的导航栏下方 `top + 6`，设置入口统一迁到 LCSwitcher 侧边栏。

## 1.1 — 交互、菜单与自动刷新（2026-12-23）

基于 0.0.12（移除 `UIRefreshControl`、对齐多任务启动）继续迭代。版本号改为两段 `1.1`，
产物文件名同步为 `LCGridLayout_v1.1-slim.dylib`；CI 与静态检查放宽为接受 `主.次` 或
`主.次.修订`。

- **宿主标题残留**：原生列表上滑后切回网格，宿主折叠的内联「App」标题会挂在导航栏中间。
  网格模式下用 `NSMapTable` 记录并按原 `hidden`/`alpha` 精确抑制宿主标题（含 30–40pt
  折叠中的大标题与 iOS 26 浮动标题胶囊），`applyMode`、布局、tab 可见性、每个同步 tick 与
  `dealloc` 全链路维护；`layoutSpacesAligned:` 更新 `contentInset` 时保持
  `contentOffset.y + contentInset.top` 的相对滚动距离，避免幻影偏移。网格自绘标题逻辑不变，
  上滑到中间仍由 `lgUpdateTitleCollapse` 驱动。
- **取消切换入口（本构建）**：不再提供原生列表与网格之间的切换——移除宿主标题透明热区、
  网格标题的单击切换手势与相关轮询挂载；安装后始终进入网格。网格标题「App」仅保留 0.45s
  长按打开设置（原生列表入口与设置整合留给后续侧边 switcher）。
- **设置面板配色**：设置页改用显式不透明的浅/深底色、卡片、分隔线与文字颜色，不再混用
  系统动态色与宿主玻璃材质；修复关闭系统深色模式时白字压在浅色半透明底上看不清的问题。
- **设置页滚动条**：`LGSheetController` 的滚动视图隐藏垂直指示条。
- **不干扰宿主**：不冻结/禁用宿主视图与手势，不在切 tab 时延迟保留或轮询隐藏覆盖层，覆盖层只存在于
  Apps 自己页面内并随页面切换。
- **长按菜单**：网格改为与原生列表一致的 `UIContextMenuInteraction` + `UIMenu`；保留网格原有
  修改名称/更换图标/恢复/卸载，仅新增直接构造 URL 的「打开数据文件夹」（`shareddocuments://`）。
  菜单标题用应用名。不提供「设置」入口：打开官方设置页必须依赖宿主列表滚动查询 banner，
  不可靠且侵入宿主，已整体移除（含卸载对宿主 banner 的调用）。
- **触觉与选中态**：首次长按时再预热 Core Haptics，交互时同步脉冲、未就绪立即回退 UIKit；
  按 HIG 分层（长按识别 0.35 / 拖动开始 0.70 / 落位 0.40），拖动 `Changed` 不震；菜单弹出
  沿用系统 `UIContextMenuInteraction` 自带触感，不叠加自定义脉冲避免双震。`LGCell` 新增
  按住（1.08×）与菜单态（1.05× 淡化），长按后持续保持到菜单关闭；Reduce Motion 下跳过
  弹簧缩放只保留状态。
- **自动刷新（事件驱动，非轮询）**：对 `Documents/Applications` 与 App Group 的
  `LiveContainer/Applications` 建立 vnode `dispatch_source`；新 bundle 以
  `LCAppInfo.plist` 的 `installationDate` + `Info.plist`/主可执行文件判定安装完成，每次写入
  重置 0.6s 静默窗口，3s 超时兜底刷新一次后停止监听。
- **卸载同步**：网格「卸载」优先复用宿主 banner 原生 `uninstall()`（其内调用
  `delegate.removeApp`，同步 `SharedModel.apps`），避免原生列表残留已删行、再次卸载报错；
  宿主菜单结构不匹配时回退本地确认 + 删除。文案仍为「卸载」，成功后不弹提示。

## 0.0.7 UI 回归修复（本地，未构建）

用户反馈 0.0.7 上「原来的列表和搜索框在背景里面了」「主页图标还在那个地方」。
排查结论：移除 `lgSuppressNativeSearch:` 后，LiveContainer 自己的搜索栏（半透明玻璃胶囊、
放大镜与「搜索」占位文字）重新浮在网格第一排图标之上；空间分页器把主空间页的
`indicatorImage` 设成 `house.fill`，房子图标只有上半截露在 tab 栏外；同时 `loadBackground`
在有背景图文件时把 `panel.backgroundColor` 设成 `clearColor`，一旦图片缺失/解码失败整个面板透明。

- 恢复宿主搜索压制：重新引入 `LGIsSearchField`/`LGCollectSearchBars` 与
  `lgSuppressNativeSearch:`（`suppressedSearchViews` 记录被隐藏的宿主搜索栏，原生模式恢复）。
  在 `applyMode`、`viewDidLayoutSubviews`、`dealloc` 调用，并在 `lgSyncLayout` 里每 0.5s 重施一次
  （SwiftUI 切 tab 会重建搜索栏）。
- 删除分页器的 `setIndicatorImage:house.fill`（`rebuildSpaces` 里），`spaceControl` 只用普通圆点；
  `lgLayoutContentWithWidth:` 中分页条位置改为 `h - safe.bottom - 24 - 8`，贴 tab 栏上沿而不是
  `CGRectGetMaxY(frame)`（原公式落在 tab 栏/安全区里被压住）。
- `loadBackground` 不再把 `panel.backgroundColor` 设为 `clearColor`，始终为
  `systemGroupedBackgroundColor`；背景图层（`backgroundView`/`dimView`）保持照旧盖在其上。

## 0.0.6 本地精简（基于 0.0.6 源码）

用户要求移除搜索框、底部「共 N 个 App」计数和「App」大标题，并顺带清理架构。

- 删除 `UISearchBar` 及其 delegate、`setSearchRevealed:animated:`、下拉展开/收起逻辑、`filter` 的名称过滤与搜索伪空间（`search` 页）、宿主搜索镜像（`nativeSearchObserver`/`mirrorNativeSearchText:`）。
- 删除底部计数按钮 `footer`、`LGFooterHeight`/`LGNextTapCount`、三击解锁（`footerTapped:`/`requestHiddenUnlock`/`setHiddenUnlocked:`/`LGSessionHiddenUnlocked`）与 `LocalAuthentication`；隐藏应用不再从网格解锁，需要时切回原生列表。`filter` 仅重建空间。
- 删除 `titleLabel` 与宿主大标题测量/持久化（`LGTitleX`/`LGTitleFont`、`lgNativeLargeTitle`/`lgNativeTitleFrame`/`lgNavLabelDump`/`cachedNativeTitle*`）；`lgLayoutContentWithWidth:` 只计算网格框与页码条，网格顶部留白收紧（`top + 6`，底部留 12）。
- 删除只为宿主搜索服务的 `LGIsSearchField`/`LGCollectSearchBars`/`LGCollectSearchFields`/`LGIsControlLike`、`lgSuppressNativeSearch:`、`lgEnsureNavGuard`/`lgAdoptHostDoubleTaps:`/`navTapGuard`、`lgCollapseHostSearchIfNeeded`、`lgTopNativeSearchFrame`、`hadNativeTopSearch`；保留 `lgFreezeHostContent:` 防止底层列表响应。
- 测试与脚本：`test_regressions.py` 不再提取 `LGFooterHeight`/`LGNextTapCount`；`test_icon_cache.py` 锚点改为下一个 `#pragma mark`；`build.sh` 去掉 `LocalAuthentication` 链接；文档同步精简。

## 0.0.6 — 启动最终图标缓存（2026-11-29）

用户反馈的是 LC 网格内应用图标重开时闪动、黑边变白边。0.0.5 源码先取原始 PNG，随后以 hasBorder:NO 生成主题图并直接替换；该路径与反馈吻合，但具体边缘像素来源尚无真机证据。0.0.6 保留既有功能。构建和自动测试已通过，真机验收以实际观察记录为准。

- 移除原始 PNG 首显路径。进程共享 NSCache + 插件自有 Library/Caches 最终 PNG；命中直接显示，不重复生成。首次缺失先中性占位，仅呈现最终图；真实主题变化保留现有图直到新图就绪，再交叉过渡，重用清理旧动画。
- 缓存按稳定应用身份、应用版本/图标资源元数据、有效外观、尺度、渲染参数版本与 LC/iOS 环境隔离；不全量哈希 Assets.car，不借用宿主 border:YES 图标缓存。自定义图片继续优先，修改/恢复自然失效。
- 外观未确定时不假定白天；生成在主队列显式 traits 下逐项执行、让出 16ms。挂载流程和 hook 范围不变；编码、原子写入和容量清理在串行后台队列完成。
- PNG 解码限制文件大小和像素尺寸；磁盘最多 512 图 / 64MiB，只清本插件平面目录。坏图安全回退；失败保持已有图/占位，下拉刷新重试。过期应用、外观、定制请求不得覆盖当前单元格。
- 新增真实 ImageIO 缓存和提取的绑定/生成方法测试，覆盖新内存下的磁盘命中、透明像素往返、主题/更新/换图/恢复/损坏/失败/过期任务与容量边界；接入 CI。新增系统 ImageIO 依赖，更新开发、安装和真机清单。

## 0.0.5 — 左右多空间（2026-11-23）

用户确认主空间保留，左右各最多 2 页，共最多 5 页。0.0.5 未真机验证，未远程发布。

- 分页 UIScrollView + 每页 UICollectionView，底部页点/主空间标记；每个空间支持纵向滚动。只实例化进入视野的单元格，避免启动加载所有空间图标。
- 不可变空间模型保留应用身份和顺序，首次升级迁移到主空间，冷启动回主空间；新安装应用进入主空间。完整身份集合包含隐藏应用，不因上锁删除其归属。
- 长按菜单逻辑保留；移动后用快照统一处理页内/跨页拖动，边缘停留 0.55s 自动翻页/创建空间，左右各限制两页。20Hz 重排/自动滚动，触摸快照持续跟手。
- 松手后清理空的附加空间并保存全部布局，主空间永不删除；取消恢复完整快照，临时空页不落盘。跨页松手按手指附近落位。
- 搜索覆盖所有可见应用，查询中禁止拖动；原生 custom 排序同步所有空间扁平顺序。没有新增 hook 或修改应用启动流程。
- 增加空间模型测试，含 20,000 次随机移动、左右边界、空页、取消、隐藏/安装/卸载和持久化往返；完整构建仍须 BUILD VERIFIED，真机项明确待测。

## 0.0.4 — 触觉诊断与原生显示同步（2026-11-23）

根据用户 0.0.3 真机反馈（除振动外满足需求）继续修改；0.0.4 尚未真机验证或远程发布。用户确认只同步原生列表，不要求停用插件后永久改写应用包。

- 替换 AudioServicesPlaySystemSound(kSystemSoundID_Vibrate) 为保留的 Core Haptics 短震引擎；失败时回退绑定当前视图的 UIKit 反馈。增加能力/错误/中断日志和两个独立测试按钮，不把 API 成功当作真实触感。
- 新增 LCAppInfo 的 displayName / iconIsDarkIcon: getter hook，核对当前上游 b0f53e8，检查参数与返回类型后安装。沿用现有映射和图片；不匹配接口时降级网格定制。
- 原生本地/共享身份隔离、安装临时目录排除、动态色缓存失效、图片缺失回退。原生已有页面可能需要重启刷新；停用后恢复原样。不写 Info.plist 或原图缓存，不改变应用启动和容器标识。
- LC 的部分 JIT URL 未转义 appName，因此禁止名称含 & # % ? =；旧定制含这些字符时原生回退原名。
- 增加原生 getter 与触觉状态的测试替身回归；构建框架改为 CoreHaptics，更新安装、验收和开发说明。

## 0.0.3 — 网格定制与交互修复（2026-11-23）

基于 vaeann `c13f20e` / `v0.0.2-beta02`，按用户要求进行本地改进，尚未真机验证或远程发布。

- 64pt/76pt 图标基准、75%–125% 中点默认滑条；网格与角标随尺寸布局。
- 定位到导航双击守卫误接管底部三击，现跳过整个插件视图，只接管宿主双击；底部改为至少 44pt 的按钮，按 0.65 秒间隔计数，并防止并发认证。
- 跟随系统/固定浅色/固定深色，保存在插件偏好中；不改变宿主外观。
- 图标菜单、成功拖动和设置长按调用 AudioToolbox 的系统振动 API，真机触感待测。
- 本地/共享 + bundle id + folder 标识定制名称和 PNG；不改应用包；分别恢复；自定义图片中心裁切为 512px。
- 原生/网格状态仅在进程内保存，冷启动默认网格；隐藏解锁同样只在进程内共享，页面重建不会自行重新上锁。
- 图标生成仅按显示需求排队，任务之间让出主队列；缓存设置成本上限，阻止过期图标回调覆盖新主题/定制。
- 增加 macOS Foundation 回归脚本；更新安装、验收、开发说明；保留已有提前挂载和标签 hook。

## 基础设施（2026-11-08）

上游只提供 `scripts/build.sh`，需要本机装完整 Xcode。本仓库在 Windows 上开发，
因此补齐了「没有 Mac 也能出包」的链路。

| 日期 | 文件 | 改动 |
|---|---|---|
| 2026-11-08 | `.github/workflows/build.yml` | 新增。macOS runner 上跑 `build.sh`，校验 Mach-O 后上传 artifact；手动触发时可自动发 Release。runner 固定 `macos-26-intel`（arm64 runner 排队 15 分钟会被系统放弃） |
| 2026-11-08 | `.github/workflows/guard.yml` | 新增。push 即跑的秒级守卫：LICENSE 哈希、敏感文件、静态自检、衍生声明完整性、关键文件存在性、LF 行尾 |
| 2026-11-08 | `.github/workflows/check-upstream.yml` | 新增。每天比对上游 commit，有新提交就开 issue（不重复开） |
| 2026-11-08 | `.github/RELEASE_TEMPLATE.md` | 新增。Release 说明模板，自动附对应 commit 的源码链接（AGPL 分发义务） |
| 2026-11-08 | `.github/UPSTREAM_ISSUE.md` | 新增。上游更新 issue 的正文模板 |
| 2026-11-08 | `.github/upstream-state.json` | 新增。记录本地已同步到的上游 commit，`check-upstream` 靠它判断 |
| 2026-11-08 | `scripts/lint.py` | 新增。Windows 本地可跑的毫秒级检查：括号 / `@end` 配对、CRLF 混入、VERSION 合法性、硬编码路径 |
| 2026-11-08 | `scripts/setup.sh` | 新增。新 clone 后一次配置：`core.autocrlf=false`、`merge.ours.driver`、upstream 远程 |
| 2026-11-08 | `scripts/render_release_notes.py` | 新增。渲染 Release 说明（避免把 heredoc 写进 YAML 块标量） |
| 2026-11-08 | `scripts/issue_body.py` | 新增。渲染上游提醒 issue 正文 |
| 2026-11-08 | `.gitattributes` | 新增。全仓库强制 LF（Windows 的 `core.autocrlf=true` 会把 1000+ 行单文件变成整篇 diff）；自有文件标记 `merge=ours` |
| 2026-11-08 | `.gitignore` | 追加 fork 本地目录忽略规则 |
| 2026-11-08 | `NOTICE.md` | 新增。衍生作品署名、上游声明、第三方组件清单 |
| 2026-11-08 | `docs/FORK.md` | 新增。本文件 |
| 2026-11-08 | `docs/DEVELOPING.md` | 新增。架构地图与二次开发入口 |
| 2026-11-08 | `README.md` | 顶部加入衍生作品声明与改动入口 |

## 0.0.1 正式版（2026-11-13）

tag `v0.0.1`，commit `317d3b3`，与 beta22 **同一份源码**（dylib 体积一致 314,352 字节）。
经 beta01–beta22 共 22 个测试版实机迭代后收口。这是第一次走 workflow 的正式版分支
（`prerelease=false`）：tag 不带 beta 后缀、Release 不带 prerelease 标记、
说明模板不插入测试版提示，发布后自动成为 Latest。

功能收口清单：冷启动直入宫格不闪、覆盖层跟随 tab 且不冻结其他页面、
标题位置/字体与宿主实测值对齐并持久化、点在跑的应用弹回窗口（微珠 `orbit_activate`）、
多任务启动跟随 LC 设置、经典模式与 JIT app 走原路径。

## 0.0.1 beta22 — 标题字体也持久化，首帧不再「先大后小」（2026-11-13）

beta21 修掉了标题位置的 16/20 之差，用户随即发现同类问题的字体版：宫格先开时，
打开 LiveContainer 后标题**先大一丢丢然后缩小**，之后怎么切都不变。

时序（和位置问题同一病根）：

| 帧 | 字体 | 行高 |
|---|---|---|
| 第一帧（探测还没成功） | `UIFontMetrics` 缩放的 34pt bold（备胎） | **39** |
| 探测成功后 | 宿主自己的字体 | **37** |

位置用 16/20 的差、字体用 39/37 的差——都是「挂载瞬间量不到，先用备胎」。

修法与位置完全对称：探测首次成功时把宿主字体对象用 `NSKeyedArchiver`
存进 `LCGridLayout.titleFont`（UIFont 支持 NSSecureCoding）；`loadView` 时有存档就
直接用它当初始字体，`adjustsFontForContentSizeCategory` 关掉（防系统再缩放一次）。
只有从未测过的首次安装才会闪一次，之后永久不闪。

## 0.0.1 beta21 — 前置真的生效、标题第一帧就归位（2026-11-13）

beta20 日志：`Guest already running (detected by orbit)` 反复出现，崩溃消失；但前置
`requestSceneSessionActivation:` 对已连接的 scene **静默无效**，用户看到「没反应」。

前置改走微珠自己的激活路径：`+[LCOrbitMultitask windows]` 枚举窗口 → 窗口上的
`appSceneVC.dataUUID` 匹配容器 → 调微珠注入的 `orbit_activate`
（`LCOrbitMultitaskUI.m:864` `class_addMethod`）。微珠自己点在跑的应用就是这条
（`launchGuest:` 第①步），是这台设备上验证过唯一有效的前置。`requestSceneSessionActivation`
降级为第二路，弹提示为第三路。

标题偏移的根因（不是「提前画好的图」）：

| | 值 | 来源 |
|---|---|---|
| 宿主大标题 x | **20** | 实测（`nativeTitle={{20.000000000000004,…}}`） |
| 搜索框推出的 x | **16** | `barX(8) + searchTextField.minX(8)` |
| beta20 挂载瞬间 | 探测失败 → 标题画在 **16** | 挂载发生在 `viewWillAppear`，当时 view 还没进 window、大标题还没渲染 |

所以宫格先开时标题在 16，切到原生变 20 —— 右移 4pt，正是「一丢丢」。原生先开时
挂载后探测已经能成功（页面早就渲染完），切宫格直接量到 20，所以严丝合缝。

修法三件套：探测失败时**保留上一次成功值**（不再写回 CGRectNull）、未成功前
**0.15s 快速重试**（成功后回 1s）、首次成功值**持久化**（`LCGridLayout.titleX`），
下次启动第一帧就在实测值上。同时把标题与搜索框的耦合删掉——iOS 26 上宿主标题
（20）和搜索文字（16）本来就不在同一条线上，搜索框推不出标题的位置。

## 0.0.1 beta20 — 改用微珠同款「拒绝」策略（2026-11-13）

beta19 上线后**仍然崩溃**，两份 `.ips` 栈帧与第一次完全一致（`setUpAppPresenter` →
`FBSSceneClientIdentity identityForProcessIdentity:` trap），加载的是 beta19 的 dylib。

复盘 beta19 为什么没用：`MultitaskWindowManager.openExistingAppWindow(dataUUID:)`
内部也是 `openWindow(id:"appView", value: dataUUID)`——**和直接启动是同一条调用**。
`openWindow` 每次都请求新的 scene session，所以「前置」实际上又建了一个 scene、
又跑了一次 `AppSceneViewController.init` → 又崩。换句话说 beta19 只是换了个入口撞同一堵墙。

正确的参考实现在微珠 `LCOrbitMultitask.launchGuest:`（`LCOrbitMultitask.m:334`）：

1. 它自己的窗口列表里有这个 guest → `orbit_activate` 前置，`return`；
2. `LCSharedUtils getContainerUsingLCSchemeWithFolderName:` 非空 → **直接拒绝**，不启动；
3. 两步都不中 → 才调 `launchMultitaskGuestApp:`。

它**从不**调用任何可能新建 scene 的接口。beta20 照这个来：

| 信号 | 来源 | 说明 |
|---|---|---|
| ① | `+[LCOrbitMultitask isRunningGuest:]` | 微珠管着窗口，最可靠；guest 字典与 `closeGuest:` 同一格式 |
| ② | `LGRunningGuest()`（容器占用锁） | LC 自己的「容器在用」判断，微珠启动前用的就是它 |
| ③ | `LGLiveSceneForContainer()` | 遍历 `connectedScenes` 的所有窗口，按公开属性 `dataUUID` 找活着的 `AppSceneViewController`；不依赖锁文件、不依赖微珠 |

任一信号命中 → **不启动**，并只做两件事之一：

- 用 `requestSceneSessionActivation:`（公开 API，激活已存在的 session，不可能新建 scene）把窗口提到前台；
- 找不到 session 就弹提示「『X』正在运行。请切换到它的窗口，或先在微珠里关闭它。」

`MultitaskManager.isUsing(container:)` 看着更对口，但它的注册函数 `registerMultitaskContainer`
**全库没有任何调用方**，列表永远为空，用不了——已核过。

判断依据在日志里：`Guest already running (detected by %@)` 的 `%@` 会写明
`orbit` / `container-lock` / `scene`，一眼能看出是哪一路命中的。

## 0.0.1 beta19 — 修「点正在运行的应用」闪退（方案无效，被 beta20 取代）

崩溃报告（`LiveContainer-2026-11-13-*.ips`）栈帧：

```
EXC_BREAKPOINT / SIGTRAP，主队列，启动后 11 秒
+[FBSSceneClientIdentity identityForProcessIdentity:].cold.1   ← FBS 断言失败分支
-[_UISceneHostingControllerAdvancedConfiguration initWithProcessIdentity:]
-[AppSceneViewController setUpAppPresenter]                     ← AppSceneViewController.m:151
PresenterReady
```

`setUpAppPresenter` 用 `RBSProcessPredicate predicateMatchingIdentifier:@(self.pid)` 找进程，
第二次启动同一容器时这个 pid 解析不到活进程，`processHandle.identity` 为 nil，FBS 直接 trap。
`@try/@catch` 拦不住信号级崩溃，所以日志里连 `Launching … via=multitask` 都没有。

原生为什么不会崩：`LCAppModel.runApp`（`LCAppModel.swift:238-244`）在启动前先调
`bringExistingMultitaskWindowIfNeeded`（同文件 519-537 行）：`openExistingAppWindow(dataUUID:)`
→ `openWindow(id:"appView", value: a.key)` 激活已有 scene；否则 `MultitaskDockManager
.bringMultitaskViewToFront(uuid:)`。命中即 `return`，绝不二次启动。

**当时（beta19）的改法，已删除**：在 `lgLaunchMultitaskEntry:` 开头加短路，
`LGRunningGuest(entry.container)` 为真时调 `+[MultitaskWindowManager
openExistingAppWindowWithDataUUID:]`，返回 YES 就跳过启动。上线后照崩，原因见下一节。

> 遗留认知：`MultitaskDockManager.bringMultitaskViewToFront` 没标 `@objc`，ObjC 侧取不到，
> 「坞里已最小化」这一路目前没有 API 可用。

## 0.0.1 beta18 — 标题落回 119.333、回收旧覆盖层（2026-11-13）

beta17 日志：`title={{20, 118.333}, {390, 37}}` vs `nativeTitle={{20, 119.333}, {59.67, 37}}`
——字号与行高已一致，只差 1pt。同一份日志里还有几十条重复的 `Layout` 行，暴露出泄漏。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `lgLayoutContentWithWidth` | 标题纵向 `top + 12` → **`top + 13`** |
| 同上 | 新增 `LGDetachOverlay` | 被替换的旧覆盖层原来只清关联对象，宿主仍 retain 它作为子控制器，每次 SwiftUI 重建就多一个实例继续布局、继续写 `Layout` 日志。现在 `willMoveToParentViewController:nil` → `removeFromSuperview` → `removeFromParentViewController` → 移出 `LGOverlays` |
| 同上 | `LGMountOverlay` / `LGTick` | 两个丢弃点都改走 `LGDetachOverlay` |

## 0.0.1 beta17 — 标题回拉 1pt、日志每次启动清空（2026-11-13）

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `lgLayoutContentWithWidth` | 标题纵向 `top + 11` → **`top + 12`**：换用宿主字体后 +11 偏高 1pt，+13 又偏低 2pt |
| 同上 | `LGInitialize` | 主队列第一条日志之前删除 `Library/Logs/LCGridLayout.log`。原来只追加、超 128KB 才重写，旧进程日志一直累积，导出的文件里全是历史版本 |

## 0.0.1 beta16 — 标题直接借宿主的字体（2026-11-13）

beta15 日志：两者 y 都是 119.333，但 `title` 高 **39**、`nativeTitle` 高 **37**。宽度 59.67 正好是
34pt bold “App” 的宽度，说明字号一致，差在字体对象上——宫格用的是
`UIFontMetrics + scaledFontForFont` 加工出来的字体。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `lgNativeTitleFrame` | 探测到宿主大标题时保存 `label.font` |
| 同上 | `lgLayoutContentWithWidth` | 布局前套用该 font（并关掉 `adjustsFontForContentSizeCategory`，避免再缩放一次），行高随之从 39 变 37 |
| 同上 | 标题纵向 | `top + 13` → **`top + 11`**：换字体后文字在 label 内上移约 1pt，加上回拉 2pt，正好抵消上次多拉的 5pt |

## 0.0.1 beta15 — 字号回退、切 tab 挂到真正的切换点（2026-11-13）

beta14 两个问题：

1. 字号 34 → 31 的依据是 `navLabels="App" 31pt {{20, 119.33}, {6.67, 37}}`，但宽度 6.67 说明
   那是导航栏里的子 label（单个字形），不是大标题。垂直方向其实已经对了——日志里
   `title={{20, 119.333}}` 与 `nativeTitle={{20, 119.333}}` 完全相等。
2. 切 tab 仍闪：恢复逻辑放在 `viewDidLayoutSubviews`，但切 tab 时覆盖层 bounds 不变，
   layout 根本不触发，那段代码一次没跑，仍靠 0.1s tick。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `loadView` | 字号 31 → **34**（与 beta13 一致） |
| 同上 | `top + 13` | 保持不变（顶部与原生 119.333 对齐） |
| 同上 | `LGInstallTabSwitchHook` | 新增。对 `SwiftUI.UIKitTabBarController` 的 `setSelectedIndex:` / `setSelectedViewController:` 做 `method_setImplementation`，先调原实现再刷新所有覆盖层的可见性。类在 dyld 构造期未加载，改为 tick 内重试（上限 30 次） |
| 同上 | `LGTick` | 首次安装成功打一条 `Tab switch hook active` |

## 0.0.1 beta14 — 标题对齐到实测基线、切 tab 不闪（2026-11-13）

beta13 实测日志（pid=3800 / 3815）给出了两个关键值：

```
title      = {{20, 114.33}, {390, 39}}      ← 宫格
nativeTitle= {{20.0, 119.33}, {59.67, 37}}  ← 宿主大标题
navLabels="App" 31pt ...
```

水平已对齐（20 = 20），垂直差 5pt，字号 34 vs 31。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `loadView` | 标题基础字号 34 → **31**（仍 bold），与宿主大标题一致 |
| 同上 | `lgLayoutContentWithWidth` | 标题 y `top + 8` → **`top + 13`**，`contentTop` 同步（否则标题底边压到搜索栏） |
| 同上 | `viewDidLayoutSubviews` | 改为 `lgUpdateTabVisibilityForce:YES`（跳过 0.15s 节流）。切回 App 页时 SwiftUI 一 layout 就恢复 panel，不再等下一次 tick；同时补一次 `bringSubviewToFront` |
| `.github/workflows/build.yml` | 计算发布标记 | tag 改为 `%02d` 补零：`v0.0.1-beta01`。GitHub 的 releases 列表按 tag 名字典序排，不补零时 `beta9 > beta13`，beta10 以后会插到 beta2 前面 |

## 0.0.1 beta13 — 覆盖层跟随 tab、边距统一 16pt（2026-11-13）

beta12 实测：四个 tab 都能看到按钮，宫格模式下切到其他 tab 会被宫格整页盖住。
日志 `Apps tab state=1 selected=?` 说明 LC 的 tab 栏不是 `UITabBar`（SwiftUI 自绘），
按 `selectedItem.title` 判断失效；同时整页覆盖说明覆盖层位于四个 tab 共享的容器。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `lgAppsTabState` | 四路探测，只有读出明确结果才返回：`tabBarController` 选中项的 `tabBarItem.title` → `UITabBar.selectedItem.title` → 可见 `UINavigationBar.topItem.title` → accessibility 里带 selected trait 的元素；都读不到返回 nil（不隐藏） |
| 同上 | `lgUpdateTabVisibility` | 非 Apps tab 时隐藏 `panel` 与按钮（**保留**透明、hitTest 穿透的 view 本身，避免探测失败后再也回不来），并 `lgFreezeHostContent:NO` 解除冻结——冻结会连其他 tab 一起禁掉交互 |
| 同上 | `LGTick` | 每个 overlay 无条件做一次 tab 检查，不依赖 `active`（SwiftUI 换 tab 时宿主可能整体离开 window） |
| 同上 | `lgLayoutContentWithWidth` | 标题 x 改为**跟随宿主大标题的实测 x**（`lgNativeTitleFrame`，1s 探测一次、排除自身 label）；读不到时先按 `searchTextField` 反推，再兜底 16；`sectionInset` 左右 12 → 16，列宽 `w-24` → `w-32`，与原生列表的 16pt 行边距一致 |
| 同上 | 测量日志 | 改为 `self.view.window` 存在后才打，切布局会重置重测；新增 `navLabels=` 输出导航栏内全部 `UILabel` 的文本/字号/frame |

## 0.0.1 beta12 — 搜索栏对齐、跟随多任务设置、按钮限定 App 页（2026-11-13）

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `lgLayoutContentWithWidth` | 搜索栏 `x=4 / w-8` → `x=8 / w-16`。UISearchBar 自带左右 8pt 内边距，改后文字边缘为 16..w-16，与标题、与宿主 `.searchable` 搜索框三线重合 |
| 同上 | `LGEntry` + `LGReadApps` | 新增 `multitaskSpecified` / `classicMode` / `jitNeeded`，从 `LCAppInfo.plist` 读取 |
| 同上 | `lgShouldUseMultitask:` | 复刻 `LCAppModel.shouldLaunchInMultitaskMode`：经典模式、需要 JIT、`spec=1` 一律否；`spec=2` 是；`spec=0` 看全局 `LCLaunchInMultitaskMode` |
| 同上 | `lgLaunchMultitaskEntry:` | 写 `selected` / `selectedContainer` 后调 `+[LCUtils launchMultitaskGuestApp:completionHandler:]`；接口缺失时返回 NO，调用方回退经典 URL 启动 |
| 同上 | `lgLaunchEntry:` | 先试多任务，失败回退；1s 节流只作用于多任务分支（`LCUtils` 会消费全局 `selected`，连点会串台） |
| 同上 | `lgOnAppsTab` / `lgUpdateTabVisibility` | LC 是单个 SwiftUI `TabView`，四个 tab 共用一个宿主，覆盖层会浮在全部页面上。读 `UITabBar.selectedItem.title` 与本地化 `lc.tabView.apps` 比对，只在 Apps tab 显示切换按钮 |

## 0.0.1 beta11 — 冷启动不再闪原生列表（2026-11-13）

现象：宫格模式持久化后，冷启动仍会看到一帧原生列表再变宫格。日志显示挂载发生在
13–30 ms，所以不是"来晚了"，而是挂上之后那一帧面板还没有 frame——`panel.frame` 只在
`viewDidLayoutSubviews` 里设置，挂载发生在定时器回调里，这一帧整层透明，于是透出
下面的原生列表。

上游原则是"不 hook 任何方法"。本版按需求改为**只交换两个 UIKit 外观回调**，其余不变。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `LGMountOverlay` | 新增。tick 与外观回调共用的幂等挂载；挂载后同步 `layoutIfNeeded`（`LGForcingLayout` 防在 layout 回调里递归） |
| 同上 | `LGIsAppListHost` | 新增。`*HostingController` + 导航栈只有 1 页 + 当前选中 tab 分支 + 标题匹配；**不要求 `view.window`**（回调时页面可能还没进 window） |
| 同上 | `UIViewController (LCGridEarlyMount)` | 新增。`method_exchangeImplementations` 交换 `viewWillAppear:` / `viewDidLayoutSubviews`，命中即挂载 |
| 同上 | `LGTitle` | `dispatch_once` 缓存（现在处在每次布局都会走的高频路径上） |
| 同上 | `LGMountOverlay` | 首次扫描结果为空时，0.35s 后补一次 `refresh`（回调节点可能早于 LC 读完应用列表） |
| 同上 | `LGInitialize` | `LGOverlays` / `LGStartTime` / 默认值 / hook 安装改为 constructor 内同步执行 |

刻意**没有**改的：`LGGridController.view.backgroundColor` 保持 `clear`。原生列表模式靠
`panel.hidden` + 这一层透明露出原生列表，改成不透明底色会把原生列表整页盖死。

## 0.0.1 beta10 — 间距对齐原生（2026-11-13）

对照原生/宫格截图测量：按钮行底边到「App」顶边，原生 ~22pt，宫格 ~12pt；搜索栏到首行
原生 ~25pt，宫格 ~16pt。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `lgTopInset` | 按钮行底边 +4 → +12（标题再低 8，合计 20，贴近原生 22） |
| 同上 | `sectionInset.top` | 4 → 10（搜索栏到首行接近原生 25） |
| `VERSION` | | 不变（0.0.1） |

## 0.0.1 beta9 — 关掉自动安全区补偿，收紧首行间距（2026-11-13）

beta8 顶部锚点正确了（标题紧贴按钮行），但标题与第一行图标之间多出约 52pt。

原因是 `UICollectionView` 的 `contentInsetAdjustmentBehavior` 默认 `.automatic`：
我们的视图挂在 safeArea 很大的宿主里，UIKit 自动补了一次顶部安全区，相当于又加了一条
大标题的高度。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `loadView` | `collection.contentInsetAdjustmentBehavior = .never`（布局我们自己控制） |
| 同上 | `lgLayoutContentWithWidth:` | 标题与网格间距 8 → 6；`sectionInset.top` 12 → 4，贴近原生首行位置 |
| 同上 | 同上 | 加一次性日志 `Layout top=… title=… grid=… inset=…` 便于核对 |
| `VERSION` | | 不变（0.0.1） |

## 0.0.1 beta8 — 顶部锚点改用按钮行（2026-11-13）

beta7 扫描 `UINavigationBar` 子视图找「高度 38–52 的一行」，在 iOS 26 的新层级里没命中，
退回旧估算，于是「原生搜索展开后切宫格」仍留一条空白。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `lgTopInset` / `lgNavButtonBottomInBar:` | 改为在导航栏里遍历所有 `UIControl`（排除类名含 Search 的），取**最小 maxY**＝按钮行底边，+4 作为标题起点。按钮行不随大标题、搜索展开移动 |
| 同上 | 兜底 | 扫不到时用 `窗口 safeArea.top + 44`（iPad 50） |
| 同上 | `lgAdoptHostDoubleTaps:` | 已接管的手势记进弱集合，不重复 `requireGestureRecognizerToFail:`；日志每会话一条 |
| 同上 | `LGTick` / `refresh` | `wasAway` 抖动不再每次触发重扫（离开 >0.4s 才刷）；`Loaded N app(s)` 仅在数量变化时记录 |
| `VERSION` | | 不变（0.0.1） |

## 0.0.1 beta7 — 顶部锚点改按钮行、运行状态角标（2026-11-13）

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `lgTopInset` | 不再用「整条 bar 高度 - 52」的估算。改为扫描 `UINavigationBar` 子视图，取高度 38–52、宽度 ≥70% 的那一行的**最小底边**＝按钮行。大标题展开、搜索展开都不会再留白 |
| 同上 | `LGRunningGuest` / `LGCanCloseGuests` / `LGCloseGuestEntry` | 运行状态取 `LCSharedUtils.getContainerUsingLCSchemeWithFolderName:`（非空＝容器被占用）；关闭走 `LCOrbitMultitask closeGuest:error:`，不存在该类的 LC 上不显示红叉 |
| 同上 | `LGCell` | 新增 `runningLight`（12pt，绿核 + 呼吸光晕，`UIAccessibilityReduceMotion` 时停动画）与 `closeBadge`（自绘红底白叉，24pt 热区）；位置分别是图标右下 / 右上 |
| 同上 | `scrollViewDidScroll` 之外的 `lgSyncLayout` | 每 1s 刷新可见 cell 的运行状态 |
| 同上 | `gestureRecognizer:shouldReceiveTouch:` | 长按落在红叉上时不再触发拖动/菜单 |
| `VERSION` | | 不变（0.0.1，beta 序号 +1） |

## 0.0.1 beta6 — 单按钮双手势、标题加粗上移、日志行去卡片（2026-11-13）

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `switchButton` 取代 `settingsButton` | 悬浮按钮合并：点按 `toggleMode` 切布局，长按 `handleSwitchLongPress:`（0.45s + 轻触感）开设置；图标显示目标模式（网格→`list.bullet`，原生→`square.grid.3x3.fill`） |
| 同上 | `lgTopInset` | 宿主大标题展开时导航栏高 ~96；减去 52 的文字带，让我们自绘的「App」紧贴按钮行，不再留一段空档 |
| 同上 | `titleLabel.font` | `preferredFontForTextStyle` 不保证粗体，改为 `systemFontOfSize:34 weight:bold` 再经 `UIFontMetrics` 缩放 |
| 同上 | `LGSheetController` | 「导出调试日志」从卡片里拿出来，直接放底色上（16pt 缩进、52pt 高） |
| `VERSION` | | 不变（0.0.1，beta 序号 +1） |

## 0.0.1 beta5 — 顶部对齐原生：App 大标题 + 下拉搜索（2026-11-13）

需求：宫格页除了内容区以外，视觉要与原生一致——顶部有「App」大标题，搜索栏平时藏着、下拉才出来。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | 新增 `titleLabel` | `UIFontTextStyleLargeTitle`（34pt 粗体）、左 16pt、栏下 8pt，与宿主大标题同款；宫格模式下宿主大标题被覆盖，所以这里复刻一份 |
| 同上 | `loadView` | 搜索栏默认 `hidden = YES`；占位符改成「搜索」；输入框底色 `tertiarySystemFillColor`，贴近原生 search field |
| 同上 | `lgLayoutContentWithWidth:height:top:safe:` | 布局拆成独立方法：标题 → 搜索（展开时占 48pt）→ 网格，展开/收起只动这三块 |
| 同上 | `setSearchRevealed:animated:` | 0.22s 动画；收起时清空输入并重过滤 |
| 同上 | `scrollViewDidScroll:` | 下拉超过 24pt 展开、上滑超过 12pt 收起；0.35s 冷却避免改帧本身触发回弹 |
| 同上 | `viewDidLayoutSubviews` | 不再依赖 `hasNativeTopSearch`（原生搜索已被压制隐藏），`top` 只跟导航栏下沿走 |
| `VERSION` | | 不变（0.0.1，beta 序号 +1） |

## 0.0.1 beta4 — 冻结宿主列表，断掉搜索展开的源头（2026-11-13）

截图确认：展开出来的空白是**导航栏被拉高**，我们的面板跟着 `navBarBottom` 一起下移。
真正触发它的是原生列表自己的手势（双击 / 滚到顶），那层在覆盖层**下面**，
挂在 `nav.view` 上的守卫根本不在同一条链路上——所以之前两版都没拦住。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | 新增 `lgFreezeHostContent:` | 宫格显示期间，把 `host.view` 里除自己以外的子视图 `userInteractionEnabled = NO`，并关掉 `host.view` 上的所有手势；切回原生/卸载时逐项恢复。列表在覆盖层下本来就不该接收输入 |
| 同上 | 新增 `lgFreezeScrollViewsIn:` | 递归找出 `scrollsToTop == YES` 的滚动视图并关掉。这是独立于触摸的系统通路，「滚到顶」正是展开搜索框的动作 |
| 同上 | `applyMode` / `lgSyncLayout` / `dealloc` | 分别做初始冻结、每 0.5s 复审（SwiftUI 会重建列表）、恢复 |
| `VERSION` | | 不变（0.0.1，beta 序号 +1） |

保留 beta3 的 `requireGestureRecognizerToFail:` 与 `searchController.active = NO` 作为第二层兜底。

## 0.0.1 beta3 — 搜索彻底压死、启动链路对齐微珠（2026-11-13）

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `lgAdoptHostDoubleTaps:` | 遍历导航区里的双击手势，`requireGestureRecognizerToFail:` 我们自己的守卫。`cancelsTouchesInView` 只挡触摸投递、挡不住别的识别器，这才是双击仍会唤起 LC 搜索的原因 |
| 同上 | `lgCollapseHostSearchIfNeeded` | 兜底：若 `navigationItem.searchController.isActive` 仍为真，直接置回 NO，不留空白展开页 |
| 同上 | `lgLaunchEntry:` | 优先调用 `LCSharedUtils.launchToGuestAppWithURL:`（进程内，和微珠一致），失败再走 `UIApplication openURL:` |
| 同上 | `lgContainerExists:` + 启动前检查 | 数据目录 `Documents/Data/Application/<uuid>`（及 group 侧）不存在时，弹窗说明「容器不存在」，可点「仍然尝试」。LC 原生列表对这类 app 同样失败，错误文案是裸文件名 |
| 同上 | `LGReadApps` | 没有 `LCDataUUID` 时，从 `LCContainers` 推断（仅当只有一个容器） |
| 同上 | `LGInitialize` | 启动探针 30ms → 16ms，窗口 1.2s → 1.6s。原生列表闪一下是挂载时机，不是注入失败。beta11 起改由外观回调（`viewWillAppear:` / `viewDidLayoutSubviews`）在首帧前挂载，轮询降级为兜底 |
| `VERSION` | | 不变（仍 0.0.1，beta 序号自动 +1） |

## 0.0.1 beta2 — 单按钮、图标与启动修复、搜索压制（2026-11-13）

四条实测反馈：布局切换按钮多余、图标首帧闪一块纯色、个别 app 点了报「未能打开文件」、
网格下双击顶部会弹出 LC 的原生搜索并把我们的搜索框盖住。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | 删除 `returnButton` / `lgUpdateSwitchButton` / `toggleMode` | 右下角只留齿轮；布局切换并入设置面板底部 |
| 同上 | `LGSheetAction` 新增 `SwitchToGrid`；`LGSheetController.nativeMode`；`buildNativeBranchInRoot:` | 原生模式下只渲染「切换到宫格布局」+ 取消，不显示看不见效果的网格设置 |
| 同上 | `LGFastIcon` | 除 Apple 固定文件名外，再读 `CFBundleIcons` / `CFBundleIconFiles`，最后扫 bundle 根目录里名字含 icon 的 PNG |
| 同上 | `LGCell` 的 `lgShowIcon:animated:` / `lgShowPlaceholder` | 真实图标淡入；占位从 `app.fill`（实心块，就是那块「纯色」）换成中性色块 |
| 同上 | `prefetchIcons` / `generateIconForEntry:` | refresh 后预取全部图标；生成完成后原地淡入可见 cell，不再 `reloadItems` |
| 同上 | `didSelectItemAtIndexPath:` | 启动 URL 补 `container-folder-name`（`LCAppInfo.plist` 的 `LCDataUUID`）；缺它时 LC 会用别的 app 的容器，报「未能打开文件」 |
| 同上 | `lgSuppressNativeSearch:` / `LGCollectSearchBars` | 网格模式隐藏宿主 search bar 并关掉交互，每 0.5s 复查（SwiftUI 会重建）；切回原生恢复 |
| 同上 | `lgEnsureNavGuard` / `gestureRecognizer:shouldReceiveTouch:` | 在 `nav.view` 上吞掉导航区空白处的双击（按钮除外），阻止 LC 的 searchable 被唤起；离开网格模式时移除 |
| 同上 | `viewDidLayoutSubviews` | 去掉 `compactTop` 的 `-44`（它会把我们的搜索框顶进导航栏）；紧凑＝紧贴栏底，宽松＝+24 |
| `VERSION` | | 保持 0.0.1（测试阶段不升版本号，只加 beta 序号） |

## 版本与发布标记（2026-11-13）

`VERSION` 用语义化三段数字（`主.次.修订`），当前从 **0.0.1** 起步。产物名只带版本号：
`LCGridLayout_v0.0.1.dylib`。Release tag 分两种：

| 阶段 | tag | 标题 | 说明 |
|---|---|---|---|
| 测试版 | `v0.0.1-beta1`、`-beta2` … | `LCGridLayout v0.0.1 beta1` | 标为 pre-release；**`VERSION` 不动**，只有 beta 序号递增 |
| 正式版 | `v0.0.1` | `LCGridLayout v0.0.1` | 去掉 beta，标记为 latest；之后改动才把 `VERSION` 升到 0.0.2 |

**规则**：只要 0.0.1 还没正式发布，所有测试包都叫 `v0.0.1-betaN`。
版本号只在**发布正式版之后**才往上走（0.0.2、0.0.3 …），不要每改一轮就升版本。

beta 序号由 `build.yml` 的「计算发布标记」步骤现算：取现存 `v{版本}-betaN` 里最大的 N 加一。
**不能用 `github.run_number`**——那是仓库级累计值，跟版本无关，几十次无关构建会把
0.0.1 的首个测试版顶成 `beta30`（已踩过）。

发布时勾选「测试版」走 beta，取消勾选就是正式版（同一份代码，只是标记不同）。

历史：2026-11-13 清空过全部 Release / tag / run / artifact；下文 v25–v34 的记录
作为上一轮迭代保留，其产物已删除。

## v30 — 手势全部移除，改为导航栏按钮（2026-11-08）

用户决定：不再用手势切布局。原生 ↔ 网格统一由导航栏右侧一个按钮负责；只保留
「网格长按空白开设置」，双击、原生长按全部删除。

起因是三个实测问题：双击工具栏空白仍会让 LC 的搜索展开（内容被推挤，即使搜索框已不可见）；
网格内长按只有列表下方的空白有效，导航栏那一行完全没反应。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | 删除 | `navDoubleTap`、`hostLongPress`、`lgEnsureHostPress`、`lgGestureAllowsTouch`、两个 delegate 方法、`handleNavDoubleTap`、`confirmSwitchToNative`、`handleHostLongPress`、`showNativeSwitchMenu`、`LGIsInteractive`、`LGCardAlertController`（接口+实现）、`UIGestureRecognizerDelegate` 遵循、以及 `footerPress` 这个只有声明没有实现的死属性 |
| 同上 | 新增 `lgInstallSwitchButton` / `toggleMode` | 导航栏右侧一个按钮，图标显示**目标**模式（网格时 `list.bullet`、原生时 `square.grid.2x2`）；`item.target` 每次重挂，`lgSyncLayout` 每 tick 补挂 |
| 同上 | `lgSuppressNativeSearch:` | 从 `alpha = 0` 改为 `hidden = YES`。前者虽然看不见，展开动画和占位还在，双击顶部仍会把内容推下去 |
| 同上 | `loadView` | 长按手势挂回 `panel`（此前挂在 `collection`，所以只有列表内部空白有效） |
| `VERSION` | | 29 → 30 |

净减约 400 行（1692 → 1328）。

## v29 — 面板从导航栏下沿开始，原生搜索栏压暗（2026-11-08）

实测 v28：网格模式下「App」大标题消失，双击空白仍会叫出 LiveContainer 的搜索。

两个问题同一个根因：`edgesForExtendedLayout` 让 `host.view` 延伸到了导航栏下方，
面板铺满全屏（`panel = view.bounds`），把大标题那块一起盖住了；`compactTop` 的 `-44`
又把我方搜索框顶进导航栏底下，于是双击落点和视觉都对不上。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `viewDidLayoutSubviews` | `panel` 改为 `(0, top, w, h-top)`，即从导航栏下沿开始，不再覆盖导航栏；所有子视图改到面板坐标系，`footer` / `collection` 用 `panelHeight` 计算 |
| 同上 | 同上 | 去掉 `compactTop` 的 `-44`（大标题可见后这个补偿会把搜索框推上去）；紧凑 = 紧贴栏底，宽松 = 再加 24pt |
| 同上 | 新增 `LGCollectSearchBars` / `lgSuppressNativeSearch:` | 遍历窗口收集 LC 的 search bar，网格模式下 `alpha = 0` + 禁用交互（保留布局，比 `hidden` 温和），并记入 weak 表以便恢复 |
| 同上 | `lgSyncLayout` | 每 tick 重新压制一次，防止 SwiftUI 切 tab 重建搜索栏后入口复活 |
| 同上 | `lgGestureAllowsTouch:` | 网格双击区域改为「面板内任意空白」（`0 <= y <= panelHeight`）；面板已不覆盖导航栏，负值就代表落在栏上，交给 LC |
| `VERSION` | | 28 → 29 |

## v28 — 网格只覆盖搜索栏与列表，保留导航栏（2026-11-08）

需求：原生页顶部有一排按钮（➕ / ❓ / 🔗 / 排序）和「App」大标题，网格模式下这些不要被覆盖，
只覆盖原生搜索栏和 app 列表。v27 为了躲开 LC 的搜索把整个导航栏藏了，等于把有用的东西一起扔了。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | `applyMode` | 删除 `setNavigationBarHidden:YES`，导航栏始终保持可见 |
| 同上 | `viewDidLayoutSubviews` | 删除维持隐藏态的调用；覆盖范围回到 `host.view`（= 搜索栏 + 列表），导航栏在 `nav.view` 上天然不被覆盖 |
| 同上 | `LGTick` / `dealloc` | 删除配套的恢复调用 |
| 同上 | 删除 `lgSetNavigationBarHidden:` | 连同声明与 4 处调用一起清掉 |
| 同上 | `lgGestureAllowsTouch:` | 网格的双击区域从「搜索框以上」放宽到「面板内任意空白」。顶栏可见后搜索框上方只剩几个点，限死在那里等于按不到；导航栏本身仍在 `panel` 之外（`inPanel.y >= 0` 拦住），不会被双击误触 |
| `VERSION` | | 27 → 28 |

保留 v27 的成果：居中卡片（`LGCardAlertController`）、设置卡片面板、手势排除逻辑。

## v27 — 网格独占全屏，双击改道，原生菜单居中（2026-11-08）

实测反馈：网格模式下双击顶部空白会把 LiveContainer 的搜索界面叫出来，整页网格被盖住；
同时双击切换本身没有生效。根因是网格模式下宿主导航栏仍显示，双击落在了它的地盘上。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | 新增 `lgSetNavigationBarHidden:` | 网格模式隐藏宿主导航栏（`setNavigationBarHidden:YES`），原生模式恢复；`applyMode`、`viewDidLayoutSubviews` 各调一次（后者是因为 `applyMode` 时视图还没进导航栈），`LGTick` 在页面失活时、`dealloc` 时兜底恢复 |
| 同上 | `viewDidLayoutSubviews` | 导航栏隐藏时忽略宿主搜索框、且不再做 `compactTop` 的 `-44` 补偿（没有大标题就没有幻影留白），`top` 直接取 `safeAreaInsets.top` |
| 同上 | `lgGestureAllowsTouch:` | 双击区域改成两段：网格 = 面板坐标 `y < 搜索框顶部`（即灵动岛下方那片）；原生 = `y > lgTopInset + 64`（搜索框以下的列表空白），彻底避开 LiveContainer 的导航栏 |
| 同上 | 删除 `lgTopBlankLimitInView:` | 区域判断内联到上面，原方法不再需要 |
| 同上 | 新增 `LGCardAlertController` | 居中卡片：半透明遮罩 + 300pt 圆角卡片 + 标题/说明/主按钮/取消，视觉与设置面板一致 |
| 同上 | `showNativeSwitchMenu` | 从底部 action sheet 换成 `LGCardAlertController` |
| `VERSION` | | 26 → 27 |

网格模式下不再有任何原生导航栏元素，双击也不会再触发 LiveContainer 的搜索。

## v26 — 双击切换布局、设置面板改卡片（2026-11-08）

需求：原生 ↔ 网格支持双击直接切换（带「是 / 否」确认，双击区域限定在搜索框上方的顶部空白，
即灵动岛下方那一条）；长按呼出设置的行为保持不变、整页空白都生效；弹出的设置菜单原来是一条
细长的 action sheet，改成规整的卡片面板。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | 新增 `LGSheetAction` + `LGSheetController` | 卡片式设置面板：标题 + 摘要、列数分段、名称开关、顶部间距分段、背景选择/移除、导出日志、切换到原生列表；`UISheetPresentationController` 的 medium/large detent，可上拉放大 |
| 同上 | 新增 `navDoubleTap` | 一个双击手势挂在宿主 `nav.view`，两种模式共用，按 `nativeMode` 决定方向 |
| 同上 | `lgTopBlankLimitInView:` | 算出「顶部空白」的下边界：我们的搜索框顶部 → 宿主搜索框顶部 → 导航栏底部，逐级回退 |
| 同上 | `lgGestureAllowsTouch:` / `gestureRecognizer:shouldReceiveTouch:` | 用 `shouldReceiveTouch` 在触摸开始就排除 `UIControl` / cell，并给双击加上顶部区域限制。这一步放在 `shouldReceiveTouch` 而不是 `shouldBegin`，是为了不让单击图标的启动被双击判定拖慢 |
| 同上 | `handleNavDoubleTap` / `confirmSwitchToNative:` | 双击后弹「确定切换到…吗？是 / 否」，确认后才切 |
| 同上 | `showSettings` / `handleSheetAction:` | 从 action sheet 改为呈现 `LGSheetController`；列数、名称、间距改完面板不关闭、背后网格实时更新，背景与日志在面板关闭后再弹选择器 |
| 同上 | `lgEnsureHostPress` | 同时挂 `hostLongPress` 与 `navDoubleTap` |
| `VERSION` | | 25 → 26 |

## v25 — 移除顶栏，入口统一为长按空白（2026-11-08）

需求：顶部「恢复原生」和「网格设置」两个按钮连占位一起去掉，下方元素上顶；
原生列表的「返回网格」浮动按钮也去掉；两个方向都改为长按空白处唤出菜单。

| 文件 | 位置 | 改动 |
|---|---|---|
| `Sources/LCGridLayout.m` | 类声明 | 删 `bar` / `returnButton` 属性；新增 `hostLongPress`；类补 `UIGestureRecognizerDelegate` |
| 同上 | `loadView` | 删除 `bar`（两个按钮 + `UIStackView`）与 `returnButton` 的创建；长按手势从 `collection` 改挂 `panel`；新建 `hostLongPress`（0.5s，默认禁用） |
| 同上 | `viewDidLayoutSubviews` | 删 `bar.frame` 与 `returnButton.frame`；`search.y` 由 `top+40` 改为 `top`；`headerHeight` 由 `40+(8 or 48)` 改为 `8 or 48`；末尾调 `lgEnsureHostPress` |
| 同上 | `applyMode` | 不再控制 `returnButton`；改为开关 `hostLongPress.enabled` 并重挂手势 |
| 同上 | `handleLongPress` | `indexPath == nil` 不再直接 return，改走空白分支：按住累计约 0.65s（0.3s 识别 + 0.35s 等待）或快速松手弹 `showSettings`，移动超过 6pt 取消；空白分支不出触感、不进入拖动 |
| 同上 | 新增 `LGIsInteractive` | 从命中视图向上找，遇到 `UIControl`/`UICollectionViewCell`/`UITableViewCell` 判为交互元素，遇到列表容器判为空白 |
| 同上 | 新增 `lgEnsureHostPress` | 把 `hostLongPress` 挂到宿主 `navigationController.view`，覆盖导航栏与整个列表区域（原生模式下我们的 panel 是隐藏的，收不到触摸） |
| 同上 | 新增 `gestureRecognizerShouldBegin:` | 命中交互元素时拒绝识别，保证原生按钮与列表行照常工作 |
| 同上 | 新增 `handleHostLongPress` / `showNativeSwitchMenu` | 原生模式长按空白 → 精简菜单（只有「切换到网格布局」+「取消」） |
| 同上 | `showSettings` | 末项改为动态切换文案与动作；iPad popover 锚点由 `bar` 改为 `view` |
| 同上 | `exportLog` | iPad popover 锚点由 `bar` 改为 `view` |
| 同上 | `dealloc` | 从宿主 view 移除 `hostLongPress` |
| `VERSION` | | 24 → 25 |

### 为什么没有改原生排序菜单

最初设想是在 LiveContainer 排序菜单（默认 / 名称升序 / 名称降序 / 上次打开 / 安装时间 / 自定义）
里加一项「网格布局」。查 `LCSS/LiveContainerSwiftUI/Views/AppList/LCAppListView.swift` 后确认做不到：

```swift
Menu {
    Picker("Sort by", selection: $sharedAppSortManager.appSortType) {
        ForEach(AppSortType.allCases, id: \.self) { ... }   // 编译期枚举
    }
}
```

选项来自 `AppSortType: CaseIterable`，运行时无法追加 case，SwiftUI 的 `Menu` 也没有
外部注入子项的 API。不改 IPA、不 hook 的前提下只能放弃，最终仍用长按。

## 0.0.8 恢复「App」大标题（本地，未构建）

- 保留左上角「App」大标题：在 `loadView` 重新加入 `titleLabel`（34pt Bold，`UIFontMetrics` 自适应，`UIColor.labelColor`），并恢复 `LGTitleX` / `LGTitleFont` 两个缓存键与 `lgNativeLargeTitle` / `lgNativeTitleFrame` 宿主大标题探测。
- `lgLayoutContentWithWidth:height:top:safe:` 恢复 `contentTop = top + 13 + titleHeight + 6`，`titleLabel.frame = CGRectMake(inset, top + 13, w - inset*2, titleHeight)`，其中 `inset` 取宿主大标题 x（缓存值 4..60 内有效，否则 16pt）。
- `showNative` / `showGrid` 重置 `lastNativeTitleProbe`，切换后立即重新测量。
- 已有的搜索栏压制、面板不透明、圆点分页指示保持不变。本次未编译、未推送。

## 0.0.8 后续（本地，未构建）：右下角悬浮按钮并入「App」大标题

- 删除右下角蓝色悬浮 `switchButton`（点击切原生/网格、长按开设置）及其布局、定位、`lgUpdateSwitchButton`、`setup` 挂载；`exportLog` 的 iPad popover 锚点改为 `self.view` 中心。
- 「App」大标题成为唯一交互入口：
  - 网格模式：插件自绘的 `titleLabel` 打开 `userInteractionEnabled`，挂 `UITapGestureRecognizer -> toggleMode` 与 `UILongPressGestureRecognizer(0.45s) -> handleSwitchLongPress:`；标题 frame 宽度收紧到文字宽度（+4pt），点「App」右侧空白不误触。
  - 原生列表模式：`lgAttachHostTitleGestures:` 探测宿主大标题（`lgNativeLargeTitle`），给宿主 UILabel 暂挂同样两个手势并标记 `UIAccessibilityTraitButton` + 无障碍提示；`lgDetachHostTitleGestures` 在切回网格 / 离开 App 标签页 / 进入编辑时移除手势并恢复原 `userInteractionEnabled`、`accessibilityTraits`、`accessibilityHint`。
  - 挂载点：`applyMode`、`lgUpdateTabVisibilityForce:`、`viewDidLayoutSubviews`、`lgSyncLayout`（SwiftUI 重建宿主大标题后自动重挂）。
- 顶部悬浮导航栏、tab 栏、搜索栏仍由宿主自己绘制，插件不改其结构；仅通过 `lgSuppressNativeSearch:` / `lgFreezeHostContent:` 做避让。
- 本次只改源码与交互预览页，未编译、未推送 Actions。

## 0.0.8（本地 → 编译）：设置面板去掉「完成」按钮

- 网格设置/布局面板的 `headerView` 去掉右上角关闭按钮（`xmark.circle.fill`），只保留标题，点空白处即可收起面板。
- 新增 `outsideDismiss` 透明点击层：面板 `viewDidAppear:` 时铺在窗口上，点标题栏/空白区域即 `closeTapped` 关闭；`viewLayoutSubviews` 保持铺满窗口并置顶，`viewWillDisappear:` 移除。
- 原生模式分支底部的「取消」按钮保留。交互预览页同步删除面板头部的「完成」按钮（点遮罩/空白处收起）。
- `VERSION` 提升到 0.0.8，推送 GitHub Actions 构建 dylib。

## 0.0.8 架构修正（本地，未构建）：对齐官方导航行为 + 修复设置面板

对照 LiveContainer 官方 `LCAppListView.swift` / `LCTabView.swift` 与真机截图，修正三处架构缺陷：

1. **设置面板回归原生 `UISheetPresentationController`**：彻底移除 `outsideDismiss` window-level overlay。它把透明视图加到 `UIWindow` 并在 `viewDidLayoutSubviews` 反复 `bringSubviewToFront`，盖在 sheet 之上导致：控件与 detent 上拉手势全部被拦截（「无法设置、无法上拉」）、系统 dimming/knockout 背景被干扰（「强制白色遮罩」）。系统 sheet 本就支持点 dimming 区收起与拖 grabber 上拉，无需自建覆盖层。
2. **底部悬浮 tab 栏语义**：`spacesPager.frame` 不再扣 `safe.bottom - 12` 裁切内容，改为占满整页高度；底部避让交给每个 `UICollectionView` 的 `contentInset.bottom`（由新增 `lgFloatingTabTopForHeight:safe:` 统一探测宿主 tab 胶囊顶边计算），`sectionInset.bottom` 归零。图标可完整滚过悬浮胶囊后方，与官方列表一致，不再「滑一半图标没了」。分页圆点定位同一 `tabTop`，消除散落的 `safe.bottom - 24 - 8` 魔数。
3. **标题折叠配套官方**：官方 `.navigationTitle` 为默认大标题模式，上滑折叠为导航栏居中内联标题。新增 `inlineTitleLabel`（17pt Semibold 居中）与 `lgUpdateTitleCollapse`，按当前 collection 的 `contentOffset.y` 淡出大标题、淡入内联标题，两个标题都挂同一套点击/长按手势，入口始终可达。

单一几何真源（`lgFloatingTabTopForHeight:safe:` / `lgNavButtonBottomInBar:`）、不自建 window 覆盖层、不重画宿主导航结构。本次仅本地源码，未编译、未推送。

### 同轮补充：滚动热路径与交互网页

- 滚动热路径不再遍历视图树：`lgTopInset` 把导航栏按钮行底边缓存到 `cachedNavButtonBottom`，`lgLayoutContentWithWidth:` 每布局次算一次 `cachedInlineCenterY`，`lgUpdateTitleCollapse` 只改 alpha / 命中开关；内联标题 frame 只在布局时写入。
- `lgFloatingTabTopForHeight:safe:` 对 window 级 `UITabBar` 探测做 0.5s 节流（SwiftUI 自绘 tab bar 时避免每次布局遍历整个窗口）。
- 交互网页 `LCGridLayout_interactive.html` 同步：新增居中内联标题 `.inline-title`（17px/600），`syncTitleScroll` 按 `y/52` 驱动大标题淡出上移、内联标题淡入，两个标题都挂 `data-title-hit`（点按切模式、长按开设置）。

### 官方对照：滚动时没有导航/菜单栏遮罩

- 复查 `LCAppListView.swift`：内容是单个 `ScrollView`，配 `.navigationTitle`（默认大标题）、4 个 `ToolbarItem`、`.searchable`；全项目仅有 `LCWebView.swift:368` 用到 `.glassEffect`，App 页无任何 `.overlay` / `.mask` / `LinearGradient` / `toolbarBackground` / `scrollEdgeAppearance` / `safeAreaInset` 自定义材质或遮罩。
- 因此滚动时导航栏、tab 栏的表现全部由系统决定，插件与预览页都不应自己生成遮罩。
- 交互预览页相应删除 `.pager` 的顶部/底部 `mask-image` 渐变（内容经过胶囊时被压暗渐隐），并收敛 `.lg-cap` / `.tabbar` 的大范围黑色外投影；玻璃胶囊本身的 `backdrop-filter` 保留（宿主自带材质）。

### 修「深黑色导航栏」：内容层铺满整页（对齐官方 ScrollView）

- 官方 `LCAppListView` 是一个铺满整页的 `ScrollView`，上滑后第一排内容从顶部玻璃胶囊后面朦胧透出；不存在一条固定的纯色导航栏带。
- 旧实现把 `spacesPager.frame` 的 y 设为 `contentTop`（约 180pt），`panel` 上方 0..contentTop 只剩不透明背景色，折叠后就成了一条"深黑色导航栏"卡住，内容根本滚不到顶部胶囊后面。
- 改为：`spacesPager.frame = (0, 0, w, h)` 铺满整页；`lgContentTop` 由 `lgLayoutContentWithWidth:` 计算，`layoutSpacesAligned:` 把它作为每个 `UICollectionView` 的 `contentInset.top`，`lgBottomInset` 作为 `contentInset.bottom`。内容起始位置不变（大标题下方），但上滑可完整经过顶部胶囊（系统 Liquid Glass 负责模糊）、下滑经过底部 tab 胶囊。
- `loadView` 中把 `titleLabel`、`inlineTitleLabel`、`spaceControl` 提到 pager 之上，避免全屏 scroll view 吞掉标题手势和圆点点击。
- 交互预览页同步：`.pager { inset: 0 }`，`.space` 的 `padding-top` 改用 `--content-top`；胶囊 `backdrop-filter` 保留。

### 对齐官方 iOS 26 scroll edge effect（本地 → 编译）

- 官方 `LCAppListView` 的渐变过渡是 iOS 26 系统 scroll edge effect（`.soft`）：沿整条顶边对滚动内容做极淡模糊并向页面底色融淡，让内容仍清晰、标题可读；WWDC25 明确要求移除工具栏后额外的背景/变暗效果以免干扰。
- 网页：新增 `.edge-top` / `.edge-bottom`（`blur(4px)` + 极淡底色渐变，mask 向下衰减到 0），标题层级提到 25 保证清晰；内容层已铺满整页，滚到胶囊后面形成柔和过渡而非硬切。
- 源码：新增 `topFadeView` / `bottomFadeView`（`CAGradientLayer`，颜色取 `systemGroupedBackgroundColor` 的 0→0.28 低 alpha，随外观刷新），放在 pager 之上、标题之下且不拦截触摸；既非白也非黑，不会出现外观跳变。
- 设置面板：`outsideDismiss` 已移除，回归系统 `UISheetPresentationController`（点空白收起、可上拉、控件可操作、外观切换不跳变）。
- 经自检后推送 CI 编译。

## 0.0.9 五点优化（自检后推送编译）

1. **设置面板固定高度、不变色、删底部项**：`showSettings` 从 `medium + large` 双 detent 改为单 `mediumDetent`，上拉 grabber 不再切 detent 触发材质/颜色变化；`preferredBackgroundEffect = nil`（iOS 16.4+）+ `preferredBackgroundColor = systemGroupedBackgroundColor`（iOS 16.0+），配合 `LGSheetController.view.backgroundColor` 同色不透明，杜绝白色半透明洗色与外观跳变；内容仍在自身 `UIScrollView` 内上下滑动。删除默认底色以下全部项：测试震动、导出调试日志、切换原生列表（含 `LGSheetAction` 枚举项、`hapticStatus`、`testHaptic:` 等）。
2. **删除主界面白点**：彻底移除 `UIPageControl *spaceControl` 及相关布局/更新/回调；`lgBottomInset` 去掉 24pt 圆点预留。左右滑动分页（`spacesPager.pagingEnabled`）保留。
3. **「App」标题随滚动上移折叠**：修正 `lgUpdateTitleCollapse` 的滚动量——`UICollectionView` 起始 `contentOffset.y = -contentInset.top`，此前直接用原始 offset 使大标题区间内 `p` 恒为 0（标题不动）。改为内容相对滚动量 `y = contentOffset.y + contentInset.top`，`p = y / threshold`，大标题沿 `largeCenterY -> cachedInlineCenterY` 上移到导航栏内联位置并淡出，内联标题同步淡入；`topFadeView` / `bottomFadeView` / `lgUpdateEdgeFades` 完全不动，保留用户已认可的官方柔和滚动边缘过渡。
4. **修复与 oilycn/LCSwitcher 的多任务启动冲突**：新增 `lgLaunchViaLCSwitcher:`，检测到 `LCSwitcher` 时按 `LCSwitcherAppInfo` + `+presentTransitionAndSwitchToApp:completion:` 交接（与 LCSwitcher 抽屉点击同一路径，宿主多任务模式下以多任务启动、已打开窗口走置顶/最小化），避免原 `livecontainer-launch` deepLink 被 LCSwitcher 快捷方式处理器截获后强制单任务切换；未安装 LCSwitcher 时回退原官方 deepLink 流程。
5. **取消隐藏软件功能**：删除 `LGEntryStateHidden`、 `LGStateFor` 的 `isHidden` 判定、`LGEntry.hidden`、长按菜单「隐藏」、`hideEntry:` 与日志 hidden 计数；所有已安装应用始终在网格中显示。保留 `LGCountHidden` 变量声明以维持 `test_spaces.py` 切片终点不变。

## 0.0.10 全局架构与线程安全自检（自检后推送编译）

在不改变任何已确认 UI 行为的前提下，对 4009 行主源码做全量架构 + 并发审查与加固：

**线程安全**
1. `LGLog` 文件追加加 `@synchronized(LGLogLock())` 串行化，避免主线程与短时回调并发 seek/write 交错；`@synchronized` 可重入，无自死锁。
2. 全局 `LGOverlays`（弱引用 NSHashTable）的所有读写统一经 `LGOverlayLock()` + `LGOverlaysSnapshot()` 快照；tab-switch hook 回调 `LGRefreshAllTabVisibility` 强制主线程执行并遍历快照，杜绝枚举期间 mount/detach 造成的 mid-enumeration mutation 与后台 UIKit 调用。
3. 三个 swizzle 安装器中可能由 constructor 与轮询计时器并发进入的 `LGInstallTabSwitchHook` 加 `LGInstallLock()` 互斥，防止两次 `method_setImplementation` 把自身 replacement 误记为原 IMP 导致无限递归；`LGInstallNativeCustomizationHooks` 仅 constructor 同步调用一次，保持无锁并注明。
4. `LGHaptics` 的 `startWithCompletionHandler` 回调改 weakSelf/strongSelf，与 `stoppedHandler`/`resetHandler` 内存语义一致。
5. `presentAlert:retries:` 与 `handleSheetAction` 中 `dispatch_after` 改 weakSelf + `view.window` 检查，避免等待期间宿主 detach overlay 后仍向脱离窗口的控制器 present。

**架构规范**
6. `showSettings` 显式 `modalPresentationStyle = UIModalPresentationPageSheet`（`sheetPresentationController` 仅在 pageSheet/formSheet 下非 nil）并对 `presentation` 判空，保证单 detent 固定高度可靠生效。
7. `scrollViewDidScroll` 增加 `self.spaces.count == 0` 防护，避免空数据源时 `(NSInteger)count-1` 下溢。
8. 清理隐藏功能遗留死代码：`LGCountHidden`、`LGReadApps(BOOL includeHidden)` 死参数、`LGEntry.multitaskSpecified`/`classicMode` 死字段、`lastTitleScrollY` 死属性；同步调整 `scripts/test_spaces.py` 切片终点为 `static NSUInteger LGCountAmbiguous,`。

**本地自检**：`scripts/lint.py` 通过；全部 CI 切片（test_regressions / test_icon_cache / test_haptics / test_spaces）提取与函数抽取断言通过；括号配对平衡；死符号清零；原生 hook 切片不引用外部锁。

## 0.0.11 修复 0.0.9/0.0.10 编译失败（5 处 clang error）

macOS CI `Build dylib` 报 5 个编译错误，均为 0.0.9 移除隐藏功能 / 改设置面板时遗留：

1. `Sources/LCGridLayout.m:598` 排序比较器残留 `a.hidden != b.hidden`（`LGEntry.hidden` 已在 0.0.9 删除）→ 删除该行。
2. `Sources/LCGridLayout.m:3274-3275` `UISheetPresentationController` 上设置 `preferredBackgroundEffect` / `preferredBackgroundColor` —— 这两个属性不属于该类（误记成其他类）→ 删除；sheet 不透明背景由 `LGSheetController.viewDidLoad` 的 `self.view.backgroundColor = UIColor.systemGroupedBackgroundColor` 保证。

全量静态复查（本地无 iOS SDK，用源码级检查模拟编译器）：
- 交叉核对所有 `@property` 声明与 `.property` 点访问，确认无已删除属性残留；
- 精确解析 134 个方法 selector 与全部 `self/weakSelf` 调用，全部匹配；
- 核对 2 处 `@available` 与 14 处 `objc_msgSend` 签名（含 LCSwitcher 桥接的 `initWithName:...` 与 `presentTransitionAndSwitchToApp:completion:` 对照上游源码）；
- 核对 70 个 static 函数与 29 个 static 变量定义完整性、CI 全部切片、括号配对、死符号清零。

自检：`scripts/lint.py` 通过；全部切片与死代码断言 PASS。

## 0.0.12 修复下拉刷新错乱 + 从宫格启动进不了多任务

1. **下拉刷新 UI 弹上去/错乱**：`newSpaceCollection` 给每个 collection 挂了 `UIRefreshControl`，下拉触发 `refresh` → `rebuildSpaces` → `layoutSpacesAligned`，同时刷新控件改写 `contentInset.top`，与手动 `contentInset.top = lgContentTop` / `lgUpdateTitleCollapse` 争抢，导致内容弹跳、「App」大标题压到第一排图标。本地应用宫格无远程数据源，移除 `UIRefreshControl` 与 `endRefreshing`，仅保留原生 `alwaysBounceVertical` 弹性回弹。
2. **系统开了多任务但从宫格点开仍单任务、不进 LCSwitcher 侧边栏**：`lgLaunchViaLCSwitcher:` 调 `+presentTransitionAndSwitchToApp:`，该方法在 `gIsMultitaskHostMode == NO`（从宿主主页点开、尚无多任务窗口）时走单任务 `dispatchSwitchToApp:`，永远建不出第一个多任务窗口，形成死锁。新增 `lgShouldLaunchInMultitask:`（对齐 `LCAppModel.shouldLaunchInMultitaskMode`：`MultitaskSpecified` 与 `LCLaunchInMultitaskMode`，`classicMode != 0` 强制单任务）与 `lgLaunchMultitaskDirectly:`（写 `selected`/`selectedContainer` 后直接调宿主 `+[LCUtils launchMultitaskGuestApp:completionHandler:]`，与官方 runApp 同一入口，不经 openURL 故不被 LCSwitcher 桌面快捷方式 hook 拦截；仅在已有容器时调用，避免新 app nil dataUUID 崩溃，否则落回官方 deepLink 由 runApp 建容器）。多任务启动优先于 LCSwitcher 单任务接管。

自检：`scripts/lint.py` 通过；全部 CI 切片、括号配对、死代码与新符号核查 PASS。
