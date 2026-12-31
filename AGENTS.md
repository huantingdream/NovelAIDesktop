# NovelAI Studio · 工程与四端适配规范（AGENTS.md）

适用于整个仓库（Flutter 3.50+ / Dart 3.14+，跨平台 **macOS / Windows / iOS / Android**）。改动桌面端或移动端通用代码时，需兼顾四端体验与无回归测试。

---

## 1. 仓库与工作流约定

- **默认交流语言**：中文；UI 默认简体中文（`zh_CN`）并保留英文实时切换。
- **核心架构**：
  - 左侧固定 `72px` 图标栏保留 5 个一级页面：`创作 (Studio)`、`词库 (Library)`、`画廊 (Gallery)`、`用量 (Account)`、`设置 (Settings)`。
  - **创作双工作区**：`创作 (Studio)` 通过顶栏胶囊在「生图 (`StudioPage`)」与「写文 (`StoryStudioPage`)」间切换。生图侧包含多角色提示词、底图/精准参考/Vibe Transfer、多图层画布、3D 姿势与自定义 glTF/MMD 模型、图片工具箱（Inpaint/Outpaint/Enhance/Upscale/Director Tools）与剪贴板读图导参；写文侧包含多章节/分卷电子书、EPUB/官网文件互导、Lorebook、TTS 语音朗读与 QuickJS 沙箱写作脚本。
  - **创作与管理分离**：创作页左侧 `StudioLibraryPanel`（词块 / AI 转换与历史 / 预设）专注快速单击插入与拖拽；独立 `词库 (LibraryManagerPage)` 提供全屏可调分栏管理（分类树、二级子分组、换装分支、一键去重、批量移动/删除）与全屏预设编辑器。
  - 每次提交前必须本地跑通：`dart format --output=none --set-exit-if-changed lib test && flutter analyze && flutter test`。
  - 严禁把 NovelAI Token、账号密码、AI API Key、Google OAuth Client Secret / Refresh Token 写入仓库、导出备份或日志。

---

## 2. macOS 与 Windows 双端原生适配硬性清单

每次涉及窗口、快捷键、文件路径、外部进程调用、字体、图标或依赖变更时，**必须逐项核对双端一致性**：

### 2.1 无边框窗口与标题栏（禁止引入 `window_manager` / `cnativeapi`）
- **严禁重新引入 `window_manager` 或 `cnativeapi`**（会破坏 macOS 点击/焦点并导致 Linux CI 缺少 `gtk+-3.0` 构建失败）。
- 窗口控制统一走零依赖原生通道 `MethodChannel('novelai_desktop/window')`（[window_chrome.dart](lib/core/services/window_chrome.dart)）：
  - **macOS**（`macos/Runner/MainFlutterWindow.swift`）：保留 `.titled` + `.fullSizeContentView`，`titlebarAppearsTransparent = true`、`titleVisibility = .hidden`；顶部左侧 `38px` 安全区让位给原生红绿灯，启动时 `NSApp.activate(ignoringOtherApps: true)` 确保窗口可立即交互；`startDragging` 走 `performDrag(with:)`，`toggleMaximize` 走 `performZoom(nil)`，最小尺寸 `980×660`。
  - **Windows**（`windows/runner/flutter_window.cpp` & `windows/runner/main.cpp`）：
    - 保留 `WS_OVERLAPPEDWINDOW` 并在 `OnCreate` 调用 `DwmExtendFrameIntoClientArea({0,0,1,0})` + `DWMWA_WINDOW_CORNER_PREFERENCE = DWMWCP_ROUND` + `SWP_FRAMECHANGED`。
    - 处理 `WM_NCCALCSIZE`（隐藏原生标题栏，保留左右下缩放边框与 Win11 圆角阴影，最大化时按 DPI 帧厚向内收缩防止画面溢出屏幕边界）。
    - 处理 `WM_GETMINMAXINFO`（按 DPI 强制最小尺寸 `960×640`）与 `WM_NCHITTEST`（顶部缩放热区）。
    - 处理 `startDragging`（`ReleaseCapture` + `WM_NCLBUTTONDOWN/HTCAPTION`）、`minimize`、`toggleMaximize`、`isMaximized`、`close`。
    - `main.cpp` 启动时读取 `SPI_GETWORKAREA` 与显示器 DPI，按工作区自动居中并夹紧至 `92%`（最大 `1380×860`，兼容 1080p 125%/150% 笔记本与 2K/4K 屏）。
    - Flutter 侧 `WindowsCaptionControls`（`— □ ×`，高度与 `42px` 顶栏严格对齐，且通过 `WidgetsBindingObserver.didChangeMetrics` 同步 `isMaximized` 图标状态）仅在 Windows 渲染。
- **MSVC 编译严格度**：Windows CMake 开启 `/W4 /WX`（警告即错误），修改 C++ 后必须确认 GitHub Actions `Build (windows-latest)` 全绿无警告。

### 2.2 外部进程、浏览器打开与路径安全
- **禁止在 Windows 使用 `cmd /c start` 打开 URL**（会因 `&` 截断 Google OAuth 链接并闪烁黑框）。[platform_opener.dart](lib/core/services/platform_opener.dart) 优先走 `MethodChannel('novelai_desktop/window')` 原生接口（`NSWorkspace` / `ShellExecuteW` / `Intent` / `UIApplication`），并在 Dart 与四端原生层双重校验 `openUrl` 仅允许 `http`/`https` 协议。仅在通道不可用时回退：
  - macOS：`/usr/bin/open <url>` / `/usr/bin/open -R <file>` / `/usr/bin/open <dir>`
  - Windows：`rundll32 url.dll,FileProtocolHandler <url>` / `explorer /select,<backslash_path>`（单参数传入避免空格/中文失效）/ `explorer <backslash_path>`
- 其他原生通道：`novelai_desktop/speech`（故事朗读）、`novelai_desktop/sparkle`（macOS Sparkle 自动更新）。
- **文件路径**：统一使用 `package:path`，严禁假设路径分隔符为 `/`。
  - 本地存图文件名与目录段统一经过 `ImageArchiveService.safeSegment`：过滤 Windows 非法字符 `\ / : * ? " < > |`、末尾点/空格以及保留设备名（`CON/PRN/AUX/NUL/COM1-9/LPT1-9`）。
  - 上传或解析云端路径（如 Google Drive）时统一先 `.replaceAll(r'\', '/')`。

### 2.3 快捷键、字体与图标
- **修饰键**：所有快捷键与 UI 提示统一通过 `DesktopPlatform.isMacOS` / `DesktopPlatform.primaryModifierLabel` 适配（macOS 为 `⌘`，Windows 为 `Ctrl`）：
  - `⌘/Ctrl + Enter`：立即生图
  - `⌘/Ctrl + 1~5`：切换 5 个主页面
  - `⌘/Ctrl + B`：折叠/展开创作页左侧词块与预设栏
- **内嵌字体**：项目内置 `assets/fonts/Inter-*.ttf`（UI）与 `assets/fonts/JetBrainsMono-*.ttf`（提示词、Seed、数值等宽），中文字体回退同时包含 `PingFang SC`（macOS）与 `Microsoft YaHei UI`（Windows）。改动 `pubspec.yaml` 字体后必须重新编译启动（不能仅靠热重载）。
- **应用图标**：macOS 位于 `macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{16,32,64,128,256,512,1024}.png`，Windows 位于 `windows/runner/resources/app_icon.ico`（需包含多分辨率 `16~256`）。更新图标时双端必须同步生成替换。

---

## 3. UI 质感、交互与同步规范

- **杜绝悬停灰闪（Hover Grey Flash）**：
  - **严禁**在 `AnimatedContainer` 中从 `Colors.transparent`（`0x00000000` 透明黑）过渡到亮色或浅灰背景/边框（会插值经过灰黑色导致闪烁）。
  - 图标按钮、左侧导航栏与顶栏胶囊悬停统一使用无延迟 `Container` + 同色透明底（`targetColor.withValues(alpha: 0.0)`），并在主题 `iconButtonTheme` 禁用默认 M3 灰色涟漪动画。
- **图片渲染抗锯齿**：
  - 画廊本地/云端缩略图统一使用 Retina 安全解码宽度（`cacheWidth: 640` / Drive `=s640`）配合 `filterQuality: FilterQuality.medium`（Mipmap 三线性滤波），杜绝二次元线稿缩略图锯齿。
- **词块目标归属尊重原则**：
  - 词块单击插入或拖拽到提示词编辑区时，**必须尊重每条词块自身声明的 `SnippetTarget`（基础正向 / 基础反向 / 人物正向 / 人物反向）** 自动路由并切换到对应分栏，仅在明确拖入具体某张角色卡 `#k` 时才定向写入该角色槽位。
- **Google Drive 同步（`appDataFolder` + `drive.file`）**：
  - 使用最小权限作用域 `https://www.googleapis.com/auth/drive.file` 与 `https://www.googleapis.com/auth/drive.appdata`（`127.0.0.1` loopback + PKCE `S256`）：可见 `NovelAI/` 目录用于存图与画廊浏览，隐藏 `appDataFolder` 用于存放设备配置、词块、预设与书籍快照。
  - 同步按修订时钟合并新增、更新与删除墓碑，并支持在画廊云端页直接浏览、导参和批量下载到本地。

---

## 4. CI 检查与 GitHub Release 发版

推送后通过 `gh run list` / `gh run watch` 核对 `.github/workflows/ci.yml` 中对应提交的运行结果。

- 推送 `main` 或向 `main` 提交 PR 时只运行 `Format, Analyze & Test`。构建、签名和发布任务应跳过，不再创建或移动 `latest` 预发布标签。
- **本机编译三端时**，在 Mac 编译 Apple 和 Android ARM64，GitHub 只构建 Windows 和签名 Android。先按 [README](README.md#在本机构建-apple-和-android-包) 将本机未签名 APK 的 `Local-APK-SHA256` 写入发版提交并推送 main。获准发版后运行 `python3 -B scripts/release_android.py vX.Y.Z --push-tag`，脚本负责准备草稿、推标签、等待 CI、验签和替换中转包。无需提前推标签或取出私钥。补齐两个 Windows 包、四个 Apple 包、签名清单和版本说明后再公开。发布后核对 Sparkle 清单和 SideStore 源。
- **发布后清理本机产物**：确认 GitHub Release 已正式公开且 Sparkle `appcast.xml` 与 SideStore `sidestore.json` 核对无误后，清理本机发版中转包和构建产物（`rm -rf dist-artifacts build/app/outputs/flutter-apk build/macos/Build/Products/Release build/ios/iphoneos`），释放磁盘空间并避免下次发版混入旧包。
- 推送 `v主版本.次版本.修订号` 标签（如 `v1.2.11`）时：
  - **默认混合发版（推荐，免等 GitHub 苹果队列）**：CI 运行 `Format, Analyze & Test`、`Build (windows-latest)`、`Build (Android APK)`、`Sign and verify Android APK` 并创建包含 Windows + Android 的 **Draft Release**；本机 Apple Silicon Mac 并行执行 `./scripts/release_apple.sh v1.2.11`，编译校验 macOS（DMG / ZIP / PKG）和 iOS 未签名 IPA 后等待 CI 草稿就绪，一次性上传并原子发布正式版（`--draft=false --latest`），避免应用内更新检查命中缺少 `.pkg` 的半成品版本。可用 `--build-only` 仅本机试编。
  - **云端兜底**：在 GitHub 仓库变量中设置 `NOVELAI_CI_BUILD_APPLE=true` 后，标签推送会自动启用 `build-apple` 并在 CI 内直接发布包含全部 7 个产物的正式版。
- 手动运行默认只检查。在 `main` 上勾选 `android_only` 可额外构建并签名 Android APK，仅上传 Actions 产物，不发布 Release。
- 若发版提交包含 trailer `Release-Platforms: windows,android`，CI 仅构建并发布 Windows 与 Android 产物，跳过 Apple 构建。
