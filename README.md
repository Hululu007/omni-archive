<p align="center">
  <img src="assets/icon.png" width="112" height="112" style="border-radius: 24px;" alt="书影馆 · Kura Logo">
</p>

<h1 align="center">书影馆 · Kura</h1>

<p align="center">
  基于 <strong>Flutter</strong> 打造的跨平台多模态阅读与影音聚合客户端（Android / iOS / macOS / Windows / Linux / Web）。<br>
  以开源项目 <a href="https://github.com/P5UEDGK/Wenku8_Flutter"><strong>Wenku8_Flutter</strong></a> 的暖纸归档美学与液态玻璃交互为蓝本，将 <strong>小说 / 轻小说、漫画、影视、动漫</strong> 统一于同一套克制、立体的视觉语言之中。
</p>

> **原项目引用与致谢（Attribution）**：本项目的暖白纸面归档视觉系统、3D 斜轴立体书架动效、悬浮奶白液态玻璃 Dock、渐进羽化边栏、图书详情页骨架屏与 4 页签悬浮阅读设置交互，深度参考并致敬了 **[P5UEDGK/Wenku8_Flutter](https://github.com/P5UEDGK/Wenku8_Flutter)**（及其上游 **[MewX/LightNovelLibrary_Wenku8_Android](https://github.com/MewX/LightNovelLibrary_Wenku8_Android)**）。本项目遵循 **GPL-2.0** 开源协议发布，并在文末完整列出全部参考与兼容的开源生态项目。

---

## 核心特性

### 1. 轻小说文库风格视觉与液态玻璃体系
- **无框暖纸 + 渐进羽化模糊**：暖白纸面（`#F4F3EF` / `#FDFCFA`）与深夜暗墨双主题，全出血滚动内容平滑穿过顶栏与底栏下方的 `ProgressiveEdgeBlur`，无硬横线割裂感。
- **左上角极简四模式切换**：仅保留 **小说 / 漫画 / 影视 / 动漫** 四模式直切，联动变换 3D 载体、分类发现页与个人书架/碟架。
- **双形态 3D 斜轴立体载体**：
  - **小说 & 漫画**：3D 斜轴立体书架（白书脊、竖排书名、滑动惯性吸附、焦点抽出抬升与封面 `Hero` 平滑飞入详情页）。
  - **影视 & 动漫**：3D 斜轴 1:1 正方形透明亚克力 CD 光盘方壳队列，焦点方壳抬升时壳内光盘在玻璃盖板下匀速旋转。
- **悬浮液态玻璃交互组件与丝滑动效**：1:1 对齐 `Wenku8_Flutter` 动效体系——全局 `NovelScrollBehavior` 回弹物理、Tab 斜切 `ArchivePlaneTransition`、`CupertinoPageRoute` 跟手侧滑返回、带速度果冻拉伸形变的悬浮 `GlassDock`、果冻按压反馈（`JellyTapSurface`）、196×54 悬浮玻璃胶囊、底部下拉关闭且支持实时透明预览正文的 `showJellySheet` 4 页签阅读设置面板。
- **Android 原生高刷新率调度**：完整对齐 `Wenku8_Flutter` 的 `HighRefreshRateController` / `FrameRateOptions`，启动自动匹配屏幕最高刷新率，并支持在设置页随时切换「自动高刷 / 系统调度 / 60Hz / 90Hz / 120Hz…」。

### 2. 全能四模态阅读与播放体验
- **小说阅读器**：清爽系统无衬线排版（支持字号、行距、左右边距、段落间距、首行缩进、多种护眼纸色）、上下滚动 / 横排翻页、文库内嵌插图渲染、多卷可折叠目录、阅读内一键换源、正文净化正则规则、离线简繁转换、章内查找、后续 20 章离线预缓存、书签摘录导出 Markdown，以及**真实系统语音听书**（Android 原生 `TextToSpeech` / Web `speechSynthesis` / macOS `say`，支持段落高亮、语速实时调节、定时关闭与自动连播下一章）。
- **漫画阅读器**：瀑布流跨章无缝连读、日漫右→左 / 左→右单页、双页模式、夜间调光遮罩、本地 CBZ / ZIP 导入。
- **影视 / 动漫单页播放器**：多源并发聚合去重，点剧集直接进入单页播放与分集选集视图，支持播放内全源检索切换线路、横屏沉浸全屏、0.5x–2.0x 倍速、双击快进/快退、屏幕锁定、画面适应/铺满、跳过片头与自定义 HTTP Header / Referer 透传。
- **空书架起步 + 持久化**：首次启动书架/碟架默认为空，收藏作品、阅读/观看进度、历史记录与书签全部本地持久化。

### 3. Android 独立原生运行时与多生态源兼容
- **全生态协议解析（用户自行导入）**：
  - **轻小说专属通道**：完整对齐 `Wenku8_Flutter` 的 XML 目录/搜索/简介/内嵌插图协议（支持 `最近更新 / 总人气 / 总推荐 / 最新入库 / 已完结 / 动画化` 排序），在小说发现页「轻小说」分区优先隔离调度 Wenku8 及轻小说专属书源，并内置 Bangumi 轻小说公开目录（15,800+ 日轻）做无源兜底门面。
  - **小说书源**：Legado / 开源阅读 JSON 书源（支持 CSS / XPath / JSONPath / 正则、GBK 编码、Cookie 持久化与目录/正文分页自动拼接）。
  - **漫画源**：Venera `ComicSource` `.js` 插件与 `index.json` 仓库。
  - **影视 / 动漫源**：TVBox / 影视仓（含 Base64 / `**` 图片隐写 / AES 脱壳与 `csp_XBPQ`）、苹果 CMS（MacCMS 直链过滤）、Kazumi XPath 规则、HGhub HPP 1.0 `.js` 订阅与 M3U 播放列表。
- **Android 原生增强**：内置 QuickJS 沙箱引擎（带 7 天本地脚本缓存）、后台隐藏 WebView 视频流嗅探器（`AndroidWebSniffer`）、Android 原生 `TextToSpeech` 桥接（`AndroidTtsController`）与系统代理自动继承。
- **极速并发与磁盘缓存**：发现页榜单/聚合结果本地磁盘缓存（启动秒开无需重复加载）、8 并发流式聚合与源健康度/延迟持久化排序熔断。

### 4. 开源纯净与个人预置分离
- **开源纯净版（默认）**：本仓库**不包含**任何第三方线上站点链接、商业片源或私有密钥，仅内置 RFC 2606 保留域名（`example.invalid`）的 4 协议格式模板与原创离线示范条目；用户可在应用内「源库」通过 URL、本地 JSON/JS 文件或粘贴配置自行导入。
- **个人预置版（自用构建）**：在应用内导入源后可通过「源库 → 导出预置包」保存至被 `.gitignore` 忽略的 `assets/sources/personal_bundle.json`，构建时传入 `--dart-define=PRELOAD_PERSONAL_SOURCES=true` 即可生成自用版。

---

## 开发与构建

```bash
# 安装依赖
flutter pub get

# 静态分析与全量测试
flutter analyze
flutter test

# 构建开源纯净版 Android Release APK
./tool/build_android_apk.sh
# 或手动执行：
flutter build apk --release --dart-define=OSS_CLEAN_BUILD=true

# 构建开源纯净版 Web 包
./tool/build_oss_web.sh
```

更多模块与架构细节见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) 及 [assets/sources/README.md](assets/sources/README.md)。

---

## 致谢与原项目引用（Credits & Attribution）

本项目在界面设计、交互范式与多生态协议兼容方面深度参考并致敬以下优秀开源项目（特别感谢原作者们的开源贡献）：

| 项目 | 仓库地址 | 参考 / 兼容内容 |
| --- | --- | --- |
| **Wenku8_Flutter**（核心视觉与交互原项目） | [P5UEDGK/Wenku8_Flutter](https://github.com/P5UEDGK/Wenku8_Flutter) | 暖白纸面归档美学、3D 斜轴书架、液态玻璃悬浮 Dock 与胶囊按钮、顶部/底部渐进模糊、图书详情页骨架屏与排版、4 页签悬浮阅读设置卡片、文库 XML 插图与交互范式 |
| **LightNovelLibrary_Wenku8_Android** | [MewX/LightNovelLibrary_Wenku8_Android](https://github.com/MewX/LightNovelLibrary_Wenku8_Android) | `Wenku8_Flutter` 的上游开源轻小说文库客户端与文库协议参考 |
| **Legado（开源阅读）** | [gedoor/legado](https://github.com/gedoor/legado) | 小说书源 JSON 规则、正文净化替换规则、本地 TXT 分章规则与换源模型兼容 |
| **Venera** | [venera-app/venera](https://github.com/venera-app/venera) | `ComicSource` JS 漫画源生态协议与多模式漫画阅读器交互参考 |
| **Kazumi** | [Predidit/Kazumi](https://github.com/Predidit/Kazumi) | 动漫 XPath 规则解析与 WebView 动态视频流嗅探思路参考 |
| **TVBox / CatVod** | [FongMi/TV](https://github.com/FongMi/TV) | 多仓配置脱壳、苹果 CMS（MacCMS）与 `csp_XBPQ` 影视源格式兼容 |
| **quickjs-kt** | [dokar3/quickjs-kt](https://github.com/dokar3/quickjs-kt) | Android 端内置轻量级 QuickJS 引擎运行支持 |

---

## 开源协议与免责声明

- 本项目遵循 **GNU General Public License v2.0（[LICENSE](LICENSE)）** 协议开源，与核心参考项目 `Wenku8_Flutter` 保持许可证一致。
- 本软件仅为本地阅读器、播放器与通用规则解析工具，**不提供、不内置、不托管任何受版权保护的小说、漫画、影视或动漫内容**。用户自行导入的任何第三方数据源均由用户自行负责合法合规使用。
