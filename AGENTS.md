# NovelAI Desktop · 工程与双端适配规范（AGENTS.md）

适用于整个仓库（Flutter 3.50+ / Dart 3.14+，跨平台桌面端 **macOS & Windows**）。所有改动必须同时满足 macOS 与 Windows 双端同等体验，不得只测 macOS 而遗漏 Windows。

---

## 1. 仓库与工作流约定

- **默认交流语言**：中文；UI 默认简体中文（`zh_CN`）并保留英文实时切换。
- **核心架构**：
  - 左侧固定 `72px` 图标栏保留 5 个一级页面：`创作 (Studio)`、`词库 (Library)`、`画廊 (Gallery)`、`用量 (Account)`、`设置 (Settings)`。
  - **创作与管理分离**：创作页左侧 `StudioLibraryPanel`（词块 / AI 转换 / 预设）专注快速单击插入与拖拽；独立 `词库 (LibraryManagerPage)` 提供全屏三栏词块管理（分类树、二级子分组、换装分支、批量移动/删除）与全屏预设编辑器。
  - 每次提交前必须本地跑通：`dart format --output=none --set-exit-if-changed lib test && flutter analyze && flutter test`。
  - 严禁把 NovelAI Token、账号密码、AI API Key、Google OAuth Client Secret / Refresh Token 写入仓库、导出备份或日志。

---

## 2. macOS 与 Windows 双端原生适配硬性清单

每次涉及窗口、快捷键、文件路径、外部进程调用、字体、图标或依赖变更时，**必须逐项核对双端一致性**：

### 2.1 无边框窗口与标题栏（禁止引入 `window_manager` / `cnativeapi`）
- **严禁重新引入 `window_manager` 或 `cnativeapi`**（会破坏 macOS 点击/焦点并导致 Linux CI 缺少 `gtk+-3.0` 构建失败）。
- 窗口控制统一走零依赖原生通道 `MethodChannel('novelai_desktop/window')`（[window_chrome.dart](lib/core/services/window_chrome.dart)）：
  - **macOS**（`macos/Runner/MainFlutterWindow.swift`）：保留 `.titled` + `.fullSizeContentView`，`titlebarAppearsTransparent = true`、`titleVisibility = .hidden`；顶部左侧 `38px` 安全区让位给原生红绿灯，启动时 `NSApp.activate(ignoringOtherApps: true)` 确保窗口可立即交互；`startDragging` 走 `performDrag(with:)`，`toggleMaximize` 走 `zoom(nil)`。
  - **Windows**（`windows/runner/flutter_window.cpp` & `windows/runner/main.cpp`）：
    - 保留 `WS_OVERLAPPEDWINDOW` 并在 `OnCreate` 调用 `DwmExtendFrameIntoClientArea({0,0,1,0})` + `DWMWA_WINDOW_CORNER_PREFERENCE = DWMWCP_ROUND` + `SWP_FRAMECHANGED`。
    - 处理 `WM_NCCALCSIZE`（隐藏原生标题栏，保留左右下缩放边框与 Win11 圆角阴影，最大化时按 DPI 帧厚向内收缩防止画面溢出屏幕边界）。
    - 处理 `WM_GETMINMAXINFO`（按 DPI 强制最小尺寸 `960×640`）与 `WM_NCHITTEST`（顶部缩放热区）。
    - 处理 `startDragging`（`ReleaseCapture` + `WM_NCLBUTTONDOWN/HTCAPTION`）、`minimize`、`toggleMaximize`、`isMaximized`、`close`。
    - `main.cpp` 启动时读取 `SPI_GETWORKAREA` 与显示器 DPI，按工作区自动居中并夹紧至 `92%`（最大 `1380×860`，兼容 1080p 125%/150% 笔记本与 2K/4K 屏）。
    - Flutter 侧 `WindowsCaptionControls`（`— □ ×`，高度与 `42px` 顶栏严格对齐，且通过 `WidgetsBindingObserver.didChangeMetrics` 同步 `isMaximized` 图标状态）仅在 Windows 渲染。
- **MSVC 编译严格度**：Windows CMake 开启 `/W4 /WX`（警告即错误），修改 C++ 后必须确认 GitHub Actions `Build (windows-latest)` 全绿无警告。

### 2.2 外部进程、浏览器打开与路径安全
- **禁止在 Windows 使用 `cmd /c start` 打开 URL**（会因 `&` 截断 Google OAuth 链接并闪烁黑框）。统一在 [platform_opener.dart](lib/core/services/platform_opener.dart) 中：
  - macOS：`open <url>` / `open -R <file>` / `open <dir>`
  - Windows：`rundll32 url.dll,FileProtocolHandler <url>` / `explorer /select,<backslash_path>`（单参数传入避免空格/中文失效）/ `explorer <backslash_path>`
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
- **Google Drive 与 Chrome 插件完全互通**：
  - 桌面端 OAuth 使用 `https://www.googleapis.com/auth/drive`（通过 `127.0.0.1` loopback + PKCE `S256`），可跨 OAuth Client 读取 `novelai-chrome-assistant` 创建的 `NovelAI/<owner12>/nai-sync-v1-*.json` 同步快照与历史原图 PNG。
  - 同步必须同时合并新增与更新（按 `updatedAt`）的预设、词块、分类（含子分组 `subgroups`）与用量统计，并支持在画廊云端页直接浏览、导参和批量下载到本地。

---

## 4. CI 双端自动构建与 GitHub Release 发版

每次推送 `main` 分支或推送 `v*` 标签后，通过 `gh run list` / `gh run watch` 确认 `.github/workflows/ci.yml` 全部 4 个 Job 均为绿色：
1. `Format, Analyze & Test`（Ubuntu）
2. `Build (macos-latest)` → 产物 `NovelAI-Desktop-macOS.dmg` & `NovelAI-Desktop-macOS.zip`
3. `Build (windows-latest)` → 产物 `NovelAI-Desktop-Windows-Setup.exe`（Inno Setup 6，`windows/packaging/installer.iss`）& `NovelAI-Desktop-Windows-Portable.zip`
4. `Publish GitHub Release` → 推送 `main` 自动刷新 `latest` 预发布版本，推送 `v*` 标签自动发布正式版本 Release，供 macOS / Windows 其他设备直接下载安装。
