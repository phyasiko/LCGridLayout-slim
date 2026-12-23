# NOTICE

## 本仓库的来源

本仓库是 [Kan9e/LCGridLayout](https://github.com/Kan9e/LCGridLayout) 的衍生作品（fork），
用于个人二次开发。

- 原始作品：LCGridLayout — LiveContainer 宿主侧图标网格插件
- 原始作者：Kan9e（<https://github.com/Kan9e>）
- 原始仓库：<https://github.com/Kan9e/LCGridLayout>
- 许可：**GNU Affero General Public License v3.0**，全文见 [LICENSE](LICENSE)
- 衍生维护：vaeann（<https://github.com/vaeann>），自 2026-11-08 起

`LICENSE` 保持 AGPL-3.0 原文，未做任何修改。本仓库对原始作品的改动见
[docs/FORK.md](docs/FORK.md)（AGPL-3.0 第 5(a) 条要求的修改标注与日期）。

## 本地修改说明

2026-11-23 的 0.0.3 / 0.0.4 / 0.0.5 基于 vaeann 的 c13f20e 继续实现用户要求，改动见 docs/FORK.md。没有向原作者仓库提交或发布此本地版本。

2026-11-29 的 0.0.6 在 0.0.5 上修复网格启动时先显示原始 PNG、再替换主题图标的路径，并增加最终图标缓存、外观校验和过期请求保护。真机显示与性能尚待验收。

原版 v24 不 hook；vaeann 分支已引入 UIKit 外观回调与 SwiftUI 标签切换 hook。0.0.4 保留已有 hook，新增两个经过接口检查的 LCAppInfo getter hook 用于原生显示同步，不修改原始 IPA。插件共存仍需真机验收，不能仅凭源码保证。

## 第三方组件

本仓库整合了 [oilycn/LCSwitcher](https://github.com/oilycn/LCSwitcher)（MIT 许可，Copyright (c) 2026 Oily / Gnoix）。
源码位于 `ThirdParty/LCSwitcher/LCSwitcher.m` 与 `LCSwitcher.h`，许可全文见 `ThirdParty/LCSwitcher/LICENSE`；
该目录保持 MIT 原样，受 MIT 许可约束，不改变本仓库其余部分的 AGPL-3.0 许可。整合后两个 `.m` 编进同一个 dylib，由 `scripts/build.sh` 一次 `clang -dynamiclib` 编译。

除上述组件外不引入其他第三方库。编译时只链接系统框架：

```
Foundation  UIKit  QuartzCore  CoreGraphics  PhotosUI  CoreHaptics  ImageIO
```

`scripts/verify_macho.py` 会校验产物只依赖 `/usr/lib/` 与
`/System/Library/Frameworks/` 下的库，出现其他依赖即拒绝出包。

## 分发义务

分发本仓库构建的二进制（dylib）时，必须同时提供对应源码。本仓库的
Release 说明里自动附上对应 commit 的源码链接，见
`.github/RELEASE_TEMPLATE.md`。
