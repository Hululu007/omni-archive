# OmniArchive 架构说明

> 本项目的界面美学与立体书架/液态玻璃交互体系参考自开源项目 [P5UEDGK/Wenku8_Flutter](https://github.com/P5UEDGK/Wenku8_Flutter)（基于 [MewX/LightNovelLibrary_Wenku8_Android](https://github.com/MewX/LightNovelLibrary_Wenku8_Android)）。

## 1. 模块分层

```
lib/
├── core/
│   ├── models/        # MediaMode(4模式)、MediaArchiveItem(含 JSON 持久化)、SourceDefinition/Bundle
│   ├── theme/         # Wenku8 暖纸视觉令牌、ArchiveBackdrop、ArchiveSection、ArchiveCode(中英文自适应)
│   ├── reader/        # TextProcessingService(净化/简繁/TXT分章) + NovelTtsService(Android/Web/macOS 听书)
│   ├── sources/       # SourceImporter、NativeDirectRuntime(Legado/TVBox/XBPQ/MacCMS/Kazumi)、
│   │                  # AndroidJsBridge、FeedCacheService、PublicCatalogService、SourceHealthService
│   ├── state/         # AppController 根状态管理（模式、空起步持久化书架/碟架、进度、书签、历史）
│   └── data/          # 原创离线示范归档（保证开源零内置源状态下也能完整体验全部界面）
├── widgets/
│   ├── liquid_glass_ui.dart          # LiquidGlassSurface、LiquidGlassCapsuleButton、ProgressiveEdgeBlur、
│   │                                 # LiquidGlassPill/SegmentedBar/Slider/Switch、ArchiveCenteredHeaderBar、骨架屏
│   ├── mode_masthead.dart            # 左上角四模式切换器（小说 / 漫画 / 影视 / 动漫）
│   ├── glass_dock.dart               # 底部悬浮奶白液态玻璃胶囊导航栏
│   ├── archive_shelf_geometry.dart   # 共享斜轴立体投影数学（书架 & 光盘匣）
│   ├── archive_scroll_simulation.dart# 惯性滑行与精确卡位物理仿真
│   ├── archive_book_carousel.dart    # 小说/漫画 3D 立体书架（含焦点封面 Hero 飞行）
│   └── archive_disc_carousel.dart    # 影视/动漫 3D 斜轴 1:1 正方形 CD 方壳队列（壳内光盘旋转）
└── features/
    ├── shell/         # 全出血 Stack + ProgressiveEdgeBlur + IndexedStack + GlassDock
    ├── discovery/     # 四模式聚合发现页（磁盘缓存秒开 + 公开榜单门面 + 并发去重）
    ├── shelf/         # 个人书架/碟架（默认为空、持久化收藏、3D/列表切换、本地文件导入）
    ├── search/        # 当前模式 / 全四模式搜索 + 线上多源并发检索
    ├── detail/        # Wenku8 1:1 图书档案页（Hero 封面、暖纸骨架屏、可折叠卷目录、悬浮玻璃开始阅读胶囊）
    ├── reader/        # 小说阅读器（渐进模糊顶底栏、4页签悬浮玻璃设置、真听书）+ 漫画阅读器（Venera 风格）
    ├── player/        # 影视/动漫单页播放器（全屏横屏、0.5x–2.0x 倍速、进度拖动、锁屏、播放内换源）
    ├── sources/       # 数据源中心（URL 订阅、本地 JSON/JS、粘贴导入、Wenku8 玻璃配置窗、测速验源）
    └── settings/      # 主题、性能开关、mature 分级门控、书签导出 Markdown

android/app/src/main/kotlin/dev/omniarchive/omni_archive/
├── MainActivity.kt          # MethodChannel 路由、GBK 编解码、TVBox AES 解密、系统代理探测
├── AndroidJsRuntime.kt      # 原生 QuickJS 沙箱（Venera / HGhub HPP / Legado JS + 7 天脚本缓存）
├── AndroidWebSniffer.kt     # 后台隐藏 WebView 视频流（.m3u8/.mp4）嗅探器
├── AndroidTtsController.kt  # 原生 Android TextToSpeech 桥接（媒体通道、引擎/中文音色枚举、逐段回调）
└── JsBootstrapScripts.kt    # Venera / HGhub / Legado JS 宿主环境垫片
```

## 2. 开源版 vs 个人预置版数据隔离设计

| 维度 | 开源纯净版（Git 仓库默认） | 个人预装版（自用构建） |
| --- | --- | --- |
| 仓库内置线上源 | **零内置**（仅提供 RFC 2606 保留域名格式模板） | 读取被 `.gitignore` 忽略的 `assets/sources/personal_bundle.json` 或 `--dart-define=PERSONAL_BUNDLE_URL` |
| 轻小说文库支持 | 完整保留 XML 目录/搜索/插图解析器及配置入口，不含私有密钥 | 在个人包中写入自己的中继接口配置或 Android 原生运行库通道 |
| 成人源分级 | `mature: true` 默认隐藏，需用户在设置中手动开启 | 同等遵守 `allowMature` 门控 |
| 开源脱敏自测 | 随时可在「源库 → 清空全部源」验证公开发行体验 | 可在「源库 → 导出预置包」一键生成最新备份 JSON |

## 3. 工程运行模型

- **源健康探测与持久化熔断（`SourceHealthService`）**：记录延迟与连续失败并持久化到 `SharedPreferences`，自动按响应速度优先调度最快健康源，单源超时自动降权熔断。
- **发现页零重载缓存（`FeedCacheService`）**：将发现页榜单与聚合结果缓存至本地，冷启动首帧即渲染，按需手动刷新。
- **流式并发聚合与换源（`MediaRuntimeClient`）**：8 并发工作池提前返回首批命中结果，打开详情页或播放器时即可边看边在后台补全备用线路。
- **跨平台听书队列（`NovelTtsService` + `AndroidTtsController`）**：跳过插图标签、按中文标点分段，在 Android 调用系统 `TextToSpeech`（并声明 Android 11+ `TTS_SERVICE` 查询权限），在 Web 调用 `speechSynthesis`，支持段落高亮、实时调速、定时关闭与自动翻章连读。
