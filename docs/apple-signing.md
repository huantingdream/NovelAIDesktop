# 在 Apple Silicon Mac 上打包和签名

从仓库根目录运行 `scripts/release_apple.sh`。示例中的 `v1.3.6` 要与 `pubspec.yaml` 和 `app_constants.dart` 的版本一致。需要 Flutter、完整 Xcode、命令行工具和 Python 3 标准库。

| 环境变量 | `--build-only` 的输出 |
| --- | --- |
| 两组都未设置 | 原有的 macOS DMG、ZIP、PKG 和 iOS 未签名 IPA |
| 只设置 macOS 组 | 三个 macOS 包使用 Developer ID 签名和公证，iOS 保留未签名 IPA |
| 设置 iOS 组 | 额外导出仅供已注册设备使用的签名 IPA，macOS 按其自身配置打包 |

**`--build-only` 跳过 GitHub 发布。配置完整 macOS 签名时，脚本仍会连接 Apple 获取时间戳，并提交应用、DMG 和 PKG 公证。** 两组变量各自独立，每组必须全部设置或全部取消。空值、缺项、签名或验证失败都会终止构建。

## Sparkle 更新签名

本机发布脚本会在四个 Apple 安装包之外生成 `appcast.xml`。Sparkle 通过 Swift Package Manager 固定在 2.11.1。工具随构建解析到 `build/macos/SourcePackages/artifacts/sparkle/Sparkle/bin`。每次更新请同时递增显示版本和构建号。不要修改应用标识、沙盒目录或钥匙串账户。

签名密钥保存在发布 Mac 的钥匙串，项目专用账户为 `com.huantingdream.novelAiDesktop.sparkle`。这不要求 Apple 付费会员。脚本会先核对钥匙串中的公钥和解压后应用内的 `SUPublicEDKey`，再签署并验证最终 ZIP 和对应的更新清单。清单按发布标签指向同一版本的 ZIP。签名后不得重新压缩、编辑清单或混用其他构建的文件。包含 Sparkle 的应用会在解压前校验签名，并在安装决定前再次请求 Flutter 保存数据。

请安全保留同一把发布密钥。迁移发布机时按 [Sparkle 密钥管理说明](https://sparkle-project.org/documentation/) 安全转移密钥，所有工具使用上述专用账户。私钥不得进入仓库、构建日志或 Release。可用 `generate_keys --account com.huantingdream.novelAiDesktop.sparkle -p` 只读取公钥。密钥缺失或不匹配时脚本会停止，普通开发可直接运行 `flutter build macos --release`。不要为已有用户自行更换公钥。

首次安装以及不含更新清单的旧版 / 云端备用构建继续提供 PKG。验证失败时不会自动切换安装器。更新签名与 Apple 公证是两套检查。临时签名下系统仍可能提示放行、访问原容器或钥匙串。应保留原存档，在权限恢复后重试，勿直接重置凭据。

## 无 Apple 证书打包

在未设置下述变量的终端运行 `./scripts/release_apple.sh v1.3.6 --build-only`。产物位于 `dist-artifacts/`。没有 Developer ID 公证的应用可能被 Gatekeeper 拦截。公开的 `NovelAI-Studio-iOS-unsigned.ipa` 要由安装者自行签名。

## macOS Developer ID

1. 在登录钥匙串中安装同一团队的 Developer ID Application 和 Developer ID Installer 证书及对应私钥。分别用 `security find-identity -v -p codesigning` 和 `security find-identity -v -p basic` 查看完整身份名称。
2. 使用 `xcrun notarytool store-credentials "novelai-notary"` 按交互提示将公证凭据存入钥匙串。脚本只需要配置名称。不要将密码、私钥或证书导出文件写入仓库或构建日志。
3. 将示例身份换成钥匙串中带团队标识的完整名称。用子 shell 将变量限定到本次命令。

```bash
(
  export NOVELAI_MAC_APP_IDENTITY='Developer ID Application: Example Company (TEAM123456)'
  export NOVELAI_MAC_INSTALLER_IDENTITY='Developer ID Installer: Example Company (TEAM123456)'
  export NOVELAI_MAC_NOTARY_PROFILE='novelai-notary'
  ./scripts/release_apple.sh v1.3.6 --build-only
)
```

脚本先签名嵌入的动态库和框架，再以 `macos/Runner/Release.entitlements` 签名应用。它检查 Hardened Runtime、可信时间戳、签名团队、App Sandbox 和调试权限。发布应用必须移除 `com.apple.security.get-task-allow`。

ZIP 不能直接贴公证票据。脚本先公证应用并贴票，再制作最终 ZIP，解压后核验应用签名和票据。DMG 用 Application 身份签名，PKG 用 Installer 身份签名，分别公证、贴票并通过 Gatekeeper 检查。若 Apple 拒绝提交，可用返回的提交编号执行 `xcrun notarytool log <提交编号> --keychain-profile "novelai-notary"` 排查原因。

## iOS Ad Hoc 私有分发

在 Apple Developer 中为 Runner 的明确 App ID（当前为 `com.novelai.desktop.novelAiDesktop`）创建 Ad Hoc 描述文件，选择 Apple Distribution 证书和已登记的目标设备。将 `.mobileprovision` 放在仓库外，并在本机钥匙串安装证书及对应私钥。通过 `security find-identity -v -p codesigning` 取得该证书前面的 40 位大写十六进制指纹。

```bash
(
  export NOVELAI_IOS_TEAM_ID='TEAM123456'
  export NOVELAI_IOS_SIGN_IDENTITY='替换为证书指纹'
  export NOVELAI_IOS_PROFILE="$HOME/Signing/NovelAI-AdHoc.mobileprovision"
  ./scripts/release_apple.sh v1.3.6 --build-only
)
```

脚本检查有效期、平台、团队、设备范围、证书指纹、App ID、钥匙串访问组和调试权限。它在单独的 Runner 副本中嵌入描述文件并签名，随后解压 IPA 复核签名、证书、描述文件和权限。此配置适用于当前单一 Runner 目标。以后引入扩展或新能力时，需要为它们配置对应的描述文件和权限。

**`dist-artifacts/NovelAI-Studio-iOS-signed.ipa` 含已注册设备信息，仅可私下分发给获准设备。** 它不用于 App Store 或 TestFlight。脚本不会上传此包，公开发布时检测到 iOS 签名变量会直接停止。每次只分发本次校验输出列出的文件，目录中可能保留更早的私有包。

## 公开发布

确认标签指向干净工作树的当前提交、已完成 `gh` 登录且需要正式发布后，去掉 `--build-only`。保留需要的 macOS 三项变量，取消全部 iOS 签名变量。命令会等待 CI 草稿，上传三个 macOS 包、未签名 IPA 和签名清单，核验七个安装文件与清单后发布。云端 Apple 兜底工作流独立运行，无法读取本机钥匙串或这些本地配置，仅提供传统 PKG 更新及 SideStore 软件源。

Apple 文档可参考[分发 macOS 软件](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)、[公证 macOS 软件](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)和[创建 Ad Hoc 描述文件](https://developer.apple.com/help/account/provisioning-profiles/create-an-ad-hoc-provisioning-profile/)。
