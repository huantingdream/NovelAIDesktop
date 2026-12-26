# NovelAI Desktop

基于 **Flutter 3.50.4 / Dart 3.14.4** 打造的独立跨平台 **NovelAI 生图桌面客户端**（支持 **Windows** 与 **macOS**），融合现代化三栏创作工作台、完整中文适配以及 `novelai-chrome-assistant` 的核心效率工作流。

## 核心功能

- **独立 NovelAI 生图引擎**
  - 原生对接 `image.novelai.net/ai/generate-image`，支持 **NAI Diffusion V5 Full / V4.5 Full & Curated / V4 / Anime V3 / Furry V3**。
  - 支持多角色独立正/反向提示词与 **5×5 可视化站位网格**（`v4_prompt` / `char_captions` / `centers`）、分辨率快捷预设、采样器与噪声调度、CFG Rescale、Variety+ / SMEA、批次生图、种子锁定与实时 Anlas 费用估算。
- **账号登录与用量看板**
  - 支持 **Persistent API Token (`pst-...`)** 与 **邮箱 + 密码登录**（本机纯 Dart Blake2b + Argon2id 派生 Access Key，不发送明文密码）。
  - 查询订阅套餐（Opus / Scroll / Tablet / Paper）与 Anlas 余额，提供基于 Anlas 的**可生成张数预测**与**近 14 天生图趋势柱状图**。
  - 「用量」页的会员卡显示订阅宽限期和实际上下文上限。展开「账号详情」可查看优先级与下次补充时间、训练步数、试用剩余次数、邮箱验证、账号状态和支付摘要。
  - 余额环形图展示订阅和另购 Anlas 的构成。优先任务有次数上限时显示剩余比例，不限次数时显示 ∞。试用条形图按实际剩余次数对比写文与生图。
  - Opus 用户可在「用量」查看 V5 常规剩余额度、额外额度和恢复速度。窗口可见时每 5 分钟自动查询，出图后补查，也可点击「刷新余额」。详见[账号查询字段对照](docs/novelai-account-fields.md)。
- **自动本地存图与图片画廊管理**
  - 生图完成后自动逐字节保存含完整元数据的原图 PNG，支持自定义子目录与文件名模板（`{date}/{preset}`、`{time}_seed{seed}_{index}`）。
  - 内置本地画廊浏览器：按目录/收藏/提示词/Seed/模型检索、内置缩放检视器、PNG 元数据完整解析、一键导回创作工坊、存为预设、在 Finder / Explorer 中定位及删除管理；同时支持外部 PNG 一键「读图导参」。
- **融合 Chrome 助手核心能力（原生重构）**
  - **积木块 / 纯文本双模提示词编辑器**：独立彩色积木块卡片（标题仅本地展示绝不发给 AI）、单块权重 `±0.1`、临时静音、排序、NovelAI 语法辅助条（加权/减权/随机候选 `||a|b||`/整理去重/实时括号闭合检测）与写入一键「撤回」。
  - **主-分结构词块库与多选拼装台**：支持角色主词块下收纳专属服装/发型/配饰/专属反向分支，单选互斥换装与多选叠加、自定义大标签与二级小分组、直放工坊/多选拼装双模式及目标角色直选。
  - **多协议 AI 自然语言转提示词**：内置 OpenAI 兼容（DeepSeek / OpenAI / Grok xAI / OpenRouter / 硅基流动 / 本地 Ollama）、Google Gemini 原生与 Anthropic Claude 原生，支持中文自然语言生成、改写工坊草稿、自动拆分多角色、模型列表拉取与连接测试。
  - **整套预设与无缝迁移**：支持画风/主体/质量词自动拆分、星标置顶、分组筛选、按项应用，并**兼容直接导入 `novelai-chrome-assistant` 导出的 JSON 备份文件**（导出文件绝不含任何密码或 API Key）。
- **现代化界面与中英双语**
  - 内置 **NovelAI 靛金 / Material 暗色 / 柔和浅色** 三套桌面主题，默认简体中文并支持一键切换英文。

## 更新与 Google Drive

- 自 v1.0.2 起，发布版启动后自动检查 GitHub 正式版。也可以在「设置 → 外观与语言」点击「检查更新」。确认后会下载并校验文件大小与 SHA-256，旧版和预发布版不会触发升级。请先保存当前工作。Windows 安装版会安装并重启，便携版会打开安装向导，macOS 会打开系统安装器。
- 自 v1.2.7 起，桌面端默认在关闭窗口后继续运行。Windows 点右上角「×」隐藏到系统托盘，单击托盘图标或重新启动程序恢复窗口，右键托盘图标可退出。macOS 点红色关闭按钮隐藏应用，点 Dock 图标恢复，按 ⌘Q 退出。可在「设置 → 外观与语言」关闭「关闭窗口后继续运行」。此选项仅在当前设备生效。
- Google Drive 默认直接使用根目录 `NovelAI/`（不再按 NovelAI 账号拆分 12 位子目录）。如果之前在旧版或 Chrome 插件下产生了 `NovelAI/<12位ID>/` 或重复 `NovelAI` 目录，可在「设置 → 存图与 Drive」点击「检查旧目录 / 一键迁移到 NovelAI/」，自动原地归并所有图片、子文件夹和同步快照（不覆盖重名文件，迁移后的空旧目录移入 Drive 回收站）。
- 桌面端会读取根目录与未迁移旧目录中的插件快照（`nai-sync-v1-*.json`）及其他桌面设备快照，只写自己的 `nai-desktop-sync-<设备编号>.json`。需要从桌面导回插件时也可使用 JSON 备份。
- 首次授权或断开后重连时，先核对 Google 账号，再按需开启词库、统计和原图直传。只开其中一类数据同步会保留本机云端快照里另一类已有的内容。
- 在「设置 → 存图与 Drive」选择「每次询问」可使用三方合并。首次遇到同一条记录的不同版本时，需要人工确认。之后以上次成功同步的内容摘要为基准，单边修改自动同步。同一词块在一端改分类、另一端改正文也能合并。两端修改相同字段，或一端删除而另一端编辑时，后台同步暂停，点击「立即同步 Drive」可逐条对比、选择版本或取消。选择「自动合并」时优先采用修改时间较新的版本。
- 固定选择「保留本地」时，同一条记录的差异按本地版本处理，仍接收远端新增的词块，但跳过仅存在于云端且没有主词块的分类。曾经同步回来的旧名称可到「词库 → 词块管理 → 清理空分类」勾选删除。操作保留词块及分支链接，分类删除会随下次同步传给其他设备。
- 「同步历史」按 Google 账号和云端目录在本机保留最近 12 份不同的配置，合计最多约 64 MiB。恢复前先保存当前版本，恢复后暂停自动同步并改为「每次询问」。检查内容后点击「立即同步 Drive」即可发布为一次新修改。历史不含原图、统计、账号凭证或 API 密钥。

## 开发与运行

```bash
flutter pub get
flutter analyze
flutter test

# macOS（需安装完整版 Xcode）
flutter run -d macos

# Windows（需安装 Visual Studio C++ 桌面开发组件）
flutter run -d windows
```

## 自动检查与正式发布

- 推送到 `main` 或向 `main` 提交拉取请求时，仅运行格式检查、静态分析和测试。工作流不会自动构建安装包或更新 `latest` 预发布版。
- 发布时同步更新应用版本和构建号，再推送三段数字版本标签（如 `v1.2.8`）。检查通过后，GitHub Actions 构建 Windows、macOS、Android 和 iOS 安装包，验证 Android 签名并发布 GitHub 正式版。
- 手动运行 `CI & Release` 默认只执行检查，不会发布版本。

## Android 发布签名

从重新签名的 v1.2.1 APK 起，Android 安装包使用固定发布证书。旧版或早期的 v1.2.1 若提示签名冲突，请先备份并确认数据可恢复，再卸载旧包、安装新版。后续覆盖安装需要保持包名、签名一致，且不能降低 Android 版本号。发新版本时同步递增 `pubspec.yaml` 中的构建号。

- 本地使用 `flutter run` 调试。直接运行 `flutter build apk --release` 生成未签名包，供发布流程使用。
- GitHub Actions 仅为正式版本标签和手动指定的 `main` Android 构建签名。独立的签名任务使用 `android-release` 环境中的 `ANDROID_KEYSTORE_BASE64`（PKCS12，别名 `novelai-android`）与 `ANDROID_KEYSTORE_PASSWORD`。拉取请求不使用签名密钥。
- 只需 Android 包时，在 Actions 中手动运行 `CI & Release`，选择 `main` 并勾选 `android_only`。检查和签名通过后，从 `novelai-desktop-android` 产物下载安装包。
- 签名后核对证书 SHA-256 指纹 `2a53f2b984aba5e803638b24fad38d30934ce6d52982c8967b417b8fe6295552`。可以用 Android SDK 的 `apksigner verify --print-certs NovelAI-Studio-Android.apk` 复核。恢复配置时需使用原始签名库，重新生成证书会导致已安装的应用无法覆盖更新。
