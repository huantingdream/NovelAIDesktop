# NovelAI Desktop

基于最新 Flutter（3.50.x / Dart 3.14.x）构建的跨平台桌面端应用框架，面向 **Windows** 与 **macOS**。

## 目录结构

```text
lib/
├── main.dart                     # 应用入口
├── app/                          # 应用引导、根 Widget、全局状态与导航定义
│   ├── app.dart
│   ├── app_controller.dart
│   ├── app_destinations.dart
│   └── bootstrap.dart
├── core/                         # 公共常量、主题配置与桌面平台适配
│   ├── constants/app_constants.dart
│   ├── platform/desktop_platform.dart
│   └── theme/app_theme.dart
├── features/                     # 业务功能模块
│   ├── shell/desktop_shell.dart  # 自适应桌面导航框架与快捷键
│   ├── workspace/                # 创作工作区（双栏编辑 + 预览画布）
│   ├── gallery/                  # 本地画廊
│   ├── presets/                  # 提示词与参数预设
│   └── settings/                 # 外观、快捷键与运行环境设置
└── shared/                       # 通用 UI 组件
    └── widgets/section_card.dart
```

## 开发环境要求

- Flutter `>= 3.50.4`（channel `stable`）
- **macOS**：完整版 Xcode（需执行 `sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer`）与 CocoaPods
- **Windows**：Visual Studio（勾选「使用 C++ 的桌面开发」工作负载）

## 常用命令

```bash
# 获取依赖
flutter pub get

# 静态代码检查
flutter analyze

# 运行测试
flutter test

# 在 macOS 上运行
flutter run -d macos

# 在 Windows 上运行
flutter run -d windows

# 打包发布版
flutter build macos --release
flutter build windows --release
```

## CI/CD

已配置 GitHub Actions 工作流（`.github/workflows/ci.yml`）：

- 推送到 `main` 或发起 Pull Request 时，自动执行格式检查、`flutter analyze`、`flutter test`。
- 同时在 `windows-latest` 与 `macos-latest` 上验证 Windows 和 macOS 桌面端构建。
