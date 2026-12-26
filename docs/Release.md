# 发布键间完整版 DMG

如果只是想在自己的 Mac 上练琴，按 [README 的源码构建步骤](../README.md#从源码构建) 操作即可。下面的流程供要向其他 Mac 用户分发应用的维护者使用。

## 选择命令

在项目根目录运行。所有模式均保留日常构建的应用和原始识谱引擎。

| 命令 | 作用 | 对外操作 |
| --- | --- | --- |
| `./scripts/release.sh --check` | 检查工具链、有效签名身份和公证配置 | 用钥匙串凭据查询 Apple，成功时不展示历史 |
| `./scripts/release.sh --local` | 用临时签名演练完整版打包、挂载及识谱 | 缺少依赖时下载官方引擎，不提交 Apple |
| `./scripts/release.sh` | 正式构建、签名、制作磁盘映像、公证、附加票据、验证 | 必要时下载引擎，向 Apple 申请时间戳并提交 DMG |

脚本不会创建 Git 标签、推送源码或上传 GitHub Releases。正式模式遇到错误就退出，不会回退到临时签名。

## 首次设置

1. 在 Apple Silicon Mac 上安装较新的 Xcode 或 Command Line Tools，确认能运行 `xcrun swiftc --version`、`xcrun --find notarytool`、`xcrun --find stapler` 和 `/usr/bin/python3 --version`。签名工具只用 Python 标准库。
2. 用 [Apple Developer Program](https://developer.apple.com/cn/programs/) 的团队账号申请 [Developer ID Application 证书](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/)，将证书及对应私钥保存在签名用 Mac 的钥匙串里。Apple Development、Apple Distribution、Developer ID Installer 都不能用于这里的 App 和 DMG 签名。
3. 配置公证。以下命令会交互式提示输入资料。使用 Apple 账户时准备团队 ID 和 [App 专用密码](https://support.apple.com/zh-cn/102654)。也可以按 `xcrun notarytool store-credentials --help` 配置自己的 App Store Connect API 密钥。请勿把密码、密钥或导出的证书写进脚本、提交或日志。

```sh
security find-identity -v -p codesigning
xcrun notarytool store-credentials Keyflow
./scripts/release.sh --check
```

如果有多张有效的 Developer ID Application 证书，请在当前终端选择其中一张。将下面的占位符换成上面列出的 40 位 SHA-1 指纹或证书全名。若只有一个有效身份且使用默认的 `Keyflow` 钥匙串配置，两项环境变量都可省略。

```sh
export KEYFLOW_SIGN_IDENTITY='证书指纹或完整名称'
export KEYFLOW_NOTARY_PROFILE='自己的钥匙串配置名'
./scripts/release.sh --check
```

4. 首次打包会调用 `./scripts/setup-omr.sh`。它校验 Audiveris 5.11.0 官方镜像，首次挂载可能要求阅读并接受上游许可。可以提前交互式完成这一步。后续重复使用经过校验的 `.vendor/Audiveris.app`。

## 每个版本

先确认 [mac/Info.plist](../mac/Info.plist) 的应用标识符、版本号和递增的构建号。发布脚本不会替你改版本、标识符或选择 Git 分支。首次对外分发前请确定长期使用的 Bundle ID，目前源码使用 `local.keyflow.cts300.keyboard`。建议从已审核的干净工作区运行完整验收 `./scripts/check-release.sh`，再执行一键发布。

```sh
./scripts/release.sh
```

1. 强制优化构建完整版，忽略日常构建的 `DEBUG`、`BUILD` 和 `KEYFLOW_VARIANT` 设置。只有预定资源和第三方声明随包分发。
2. 在隔离目录中签署 JAR 中的原生库、Java 运行时、识谱助手及主应用。正式签名启用加固运行时与安全时间戳，主应用声明音频输入，JVM 启动程序声明 JIT。不会给应用全局关闭库验证。原始依赖保持不变。
3. 生成含「键间.app」和「Applications」快捷方式的只读压缩 DMG，用同一 Developer ID 签署。挂载后检查嵌套签名，调用映像内的真实助手识别自制 PDF、JPEG、PNG，结果与预期对照。
4. 仅向 Apple 提交完成签名的最外层 DMG，等待 `Accepted`。随后附加并验证公证票据，用 Gatekeeper 评估映像和映像中的应用。最后计算 SHA-256。

正式输出在 `dist/`，例如 `Keyflow-0.7.0-7-arm64.dmg` 和同名的 `.dmg.sha256`。正式模式会拒绝覆盖同一版本和构建号的现有文件。失败时以脚本退出状态为准，此时可能还留有上一轮产物。公证回执及可取得的日志放在 `dist/logs/`，仅供本地排查。

**本机演练包不能公开分发。** `--local` 输出到 `dist/local/`，文件名带 `LOCAL-ONLY`。临时签名没有团队 ID，JVM 启动器在演练中不启用加固运行时，正式模式全部启用。演练无法证明正式签名下的 Java 加载、时间戳、公证及首次打开能成功。

## 发布前复核

- 只分发同一轮成功产出的 DMG 及校验文件。在下载目录用 `shasum -a 256 -c 文件名.dmg.sha256` 核对。签名、公证后不要再修改包内文件。
- 在另一台未运行过键间的 Mac 上通过浏览器下载，拖入「应用程序」，断网启动，测试内置 PDF、照片识谱、麦克风授权、MIDI 和旧版本曲库升级。主程序最低部署版本为 macOS 14，完整版图像路径另需验证系统兼容性。
- 将版本和兼容范围、安装方法、[键间非商业许可及禁止 Claude 处理源码的条款](../LICENSE) 和[第三方许可及对应源码入口](ThirdParty/README.md) 放在下载处。精简版和完整版都在 `Contents/Resources/LICENSE` 中保留键间许可。发布脚本还会在挂载 DMG 后比对键间与 Audiveris 的许可文件。另请核对 Java 运行时和随附库的再分发条件与源代码可用性。
- GitHub 源码快照与开发仓库的私有历史可以分开维护。公开前审查提交清单与归档内元数据。避免上传本机日志、曲库、凭据、旧的未清理历史或测试 DMG。

## 常见故障

| 提示或现象 | 处理 |
| --- | --- |
| 证书数量不匹配 | 在「钥匙串访问」的「我的证书」确认有效期和私钥。多张证书需显式选定。 |
| 找不到公证配置 | 检查钥匙串是否解锁、网络和配置名。用 `store-credentials` 重新交互验证。 |
| 识谱依赖校验失败 | 保留错误文件供检查，将旧缓存移出 `.vendor/` 后重新下载。升级引擎时同时核对镜像和 CodeDirectory 的固定摘要、许可、原生库及回归样本。 |
| 加固运行时下识谱失败 | 查看助手和 JVM 的签名、团队 ID、JIT 授权及原生库。检查被 JVM 解压的 JAR 依赖。不建议通过关闭系统安全检查处理。 |
| 公证未通过或连接中断 | 在 `dist/logs` 查找请求编号，用 `xcrun notarytool info 请求编号 --keychain-profile Keyflow` 检查状态。用 `xcrun notarytool log 请求编号 --keychain-profile Keyflow` 查看具体文件与错误。修复后重跑发布。 |
| 挂载或弹出失败 | 关闭正在访问挂载目录的窗口和终端。用 `hdiutil info` 查看挂载位置，确认后用 `hdiutil detach` 卸载并重试。 |

参考 Apple 的[签署 macOS 代码](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac)、[封装和验证](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution)与[自定义公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)。
