# 数据源预置与开源分离说明（Personal Preload vs Open-Source Clean）

本应用严格分离 **应用主体（开源）** 与 **第三方内容源（用户自导）**：

## 1. 开源发布模式（默认）
- Git 仓库中仅包含本说明文件与纯结构示例 `example_bundle.template.json`，**不包含任何第三方站点链接、私有接口密钥或侵权源**。
- 开源用户安装后，可通过应用内 **「我的 / 设置 → 数据源中心」** 导入或订阅：
  - **轻小说文库（Wenku8）** 数据源配置 JSON / 运行时接口
  - **Legado 书源**（单条或数组 `bookSources.json` URL / 本地文件 / 剪贴板）
  - **Venera 漫画源**（单文件 `.js` 或源仓库索引 JSON）
  - **HGhub HPP 1.0 影视/动漫插件**（单文件 `.js` 或 `manifest.json` / `subs/vod.json` 订阅链接）

## 2. 个人预装模式（你的自用版本）
1. 在应用内配置并导入好你自己的全部数据源（包括轻小说文库、Legado 书源、Venera 漫画源、HGhub 插件）。
2. 在 **数据源中心** 点击 **「导出个人预置包」**，将导出的 JSON 保存为：
   ```
   assets/sources/personal_bundle.json
   ```
   > 该文件名已被写入 `.gitignore`，不会被提交到开源仓库。
3. 打包自用版时启用预加载开关：
   ```bash
   flutter build apk --release --dart-define=PRELOAD_PERSONAL_SOURCES=true
   # 或直接指向你私有托管的订阅包（同样不入库）：
   flutter build apk --release --dart-define=PERSONAL_BUNDLE_URL=https://your-private-host/bundle.json
   ```
4. 开源发布构建时保持默认（或显式传入 `--dart-define=OSS_CLEAN_BUILD=true`），同时确保不打包 `personal_bundle.json`，即可生成纯净开源版本。
