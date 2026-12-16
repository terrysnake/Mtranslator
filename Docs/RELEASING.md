# 译声发布检查 · Release checklist

[简体中文首页](../README.md) · [English README](../README.en.md) · [License](../LICENSE)

## 在干净的检出目录中构建 / Clean build

使用 Apple 芯片 Mac 和带 macOS 26.4 或更新 SDK 的 Xcode。`Package.swift` 可直接用 Xcode 打开。仅在改动图标时需要运行 `swift Scripts/Icon.swift`。

Use Apple silicon and Xcode with the macOS 26.4 SDK or later. Open `Package.swift` in Xcode to browse the project. Run `swift Scripts/Icon.swift` only if regenerating the icon.

```sh
xcodebuild -version
xcrun --sdk macosx --show-sdk-version
swift test
./Scripts/build.sh
codesign --verify --strict --verbose=2 dist/Mtranslator.app
(cd dist && shasum -a 256 -c Mtranslator-arm64.zip.sha256)
```

脚本在 `dist/` 生成应用、ZIP 及校验文件。签名前会去除发布副本中的调试路径，打包后会解压验证签名。自动测试使用合成音频和模拟会话，无需 API 密钥或本地翻译模型。

The script writes the app, ZIP and checksum to `dist/`. It strips debug paths from the distribution copy before signing, then extracts the ZIP to check the signature. Automated tests use synthetic audio and simulated sessions, with no API key or translation models required.

[GitHub Actions](../.github/workflows/ci.yml) 在主分支推送、拉取请求和手动运行时执行测试与打包。仅手动运行保留临时签名的构建产物，保存 7 天。工作流不发布 Release。

CI tests and packages on pushes to `main`, pull requests and manual runs. Only manual runs retain the ad hoc build for seven days. There is no automatic release.

## 源码与隐私 / Source and privacy

检查 `git ls-files` 中的所有文件和截图，并确认 Git 提交身份可公开。用 `./Scripts/package-source.sh` 将当前 Git 暂存区导出为源码 ZIP 和 SHA-256 文件。脚本只用于维护者打包。普通用户可以直接从解压的源码运行 `./Scripts/build.sh`。

Review the files listed by `git ls-files`, screenshots and commit identity. Maintainers can run `./Scripts/package-source.sh` to export the Git index as a source ZIP with a SHA-256 checksum. Building the app from that ZIP needs no Git checkout.

两种打包脚本都省略 ZIP 中的本机用户和组编号。发布前解压并扫描两个最终包，确认没有个人路径、密钥、录音、私人字幕及本地配置。不要直接压缩工作目录。

Both scripts omit local user and group IDs from ZIP headers. Extract and scan the final archives for personal paths, credentials, audio, private captions and local settings. Keep the working directory out of the release.

## 发布前试用 / Smoke tests

- [ ] 对照 `Resources/Info.plist` 检查版本、构建号、最低系统和权限文案。核对[许可](../LICENSE)与商业授权入口，确认仓库开启了 Issues。
  Verify version, build number, minimum OS, permission descriptions, license and the commercial request form. Enable Issues.
- [ ] 若合入了外部贡献，核实其许可范围是否涵盖计划中的分发和商业授权。
  Check that permissions for any third-party contributions cover the planned distribution and commercial licensing.
- [ ] 断开网络前准备好模型。在 Apple 本地模式下试译英语和中文示例，确认交换方向、停止、离线翻译和朗读。
  Prepare models, go offline, try both English and Chinese samples, swap languages and check stop and read-aloud.
- [ ] 使用有权采集的内容，分别验证系统音频和麦克风。检查拒绝权限、浮窗全屏、换屏、缩放、停止与收起。
  With permission, test both inputs separately, denied access, full screen, display changes, resizing, stopping and hiding.
- [ ] 导出双语 TXT 和两条 SRT，核对最后一句、停顿与时间戳。
  Check the last sentence and timestamps in bilingual TXT and both SRT tracks.
- [ ] 如需实测 OpenAI，用自己的测试密钥和合成示例，确认授权与费用。不要把密钥、原始录音或私人字幕写入仓库、日志或 Release。
  A live OpenAI check uses a personal test key and incurs API charges. Use the sample. Keep credentials, recordings and private captions out of source, logs and releases.

## 分发 / Distribution

默认的本机临时签名仅用于本地测试。要分发经过公证的应用，给 `Scripts/build.sh` 的 `SIGN_IDENTITY` 环境变量传入本机的 Developer ID Application 签名身份。脚本会启用强化运行时并请求时间戳。签名后按 [Apple 公证指南](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)提交、检查结果并装订公证票据。脚本不会自动提交公证。

The default ad hoc signature is for local tests. For distribution, set `SIGN_IDENTITY` to a local Developer ID Application identity when running the build script. It enables the hardened runtime and requests a timestamp. Follow [Apple’s notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) to submit, inspect the result and staple the ticket separately.

装订后重新打包并计算最终校验值。先确认票据验证成功，再依次运行后续命令。
After stapling, validate the ticket before rebuilding the archive and its checksum.

```sh
cd dist
xcrun stapler validate Mtranslator.app
codesign --verify --strict --verbose=2 Mtranslator.app
stage="$(mktemp -d)"
/usr/bin/zip -q -X -y -r "$stage/Mtranslator-arm64.zip" Mtranslator.app
mv "$stage/Mtranslator-arm64.zip" .
rmdir "$stage"
shasum -a 256 Mtranslator-arm64.zip > Mtranslator-arm64.zip.sha256
shasum -a 256 -c Mtranslator-arm64.zip.sha256
```

从最终 ZIP 解压，在另一台 Mac 上验证首次启动和权限。创建 GitHub Release 草稿时，注明支持的系统、签名及公证状态、已知限制和商业授权方式。仅附最终 ZIP 及匹配的 SHA-256 文件。预览版本标为 Pre-release。

Extract the final ZIP and test first launch and permissions on a second Mac. In the GitHub Release draft, list OS support, signing and notarization status, known limitations and commercial terms. Attach the final ZIP and matching SHA-256 file. Mark preview builds as pre-releases.
