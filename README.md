# 键间 · Keyflow

**在 Mac 上按自己的速度练琴。** 弹下第一个音就开始，键间会根据落键时间估算速度。练完可以回放，看看哪一拍抢了、哪只手慢了，再跳回那两小节重练。没有接琴也能用电脑键盘试弹。

[从源码构建](#从源码构建) · [第一次练习](#第一次练习) · [练习指南](docs/Guide.md) · [更新记录](CHANGELOG.md) · [开发者分发指南](docs/Release.md) · [许可](LICENSE)

**仅限非商业使用。** 可以自行编译、修改和免费分享。禁止将键间源码或片段交给 Claude、Claude Code 或 Anthropic API 处理，包括通过编辑器插件和第三方服务转交。详见[键间许可协议](LICENSE)。

## 适合怎样的练习

- **慢练和合手**　对照大谱表或原谱，选左手、右手或双手。慢练时应用会等你弹齐和弦，打开「连续跟弹」后可以一口气弹完，再看错音、漏音和双手时差。
- **反复练一段**　选中几个小节，先听示范或唱名。用 MIDI 或电脑键盘练完选段，松开琴键和踏板就能再来一遍。每遍单独保存。
- **跟拍和复盘**　选择节奏型或自定义拍点。点落键图上的彩条，查看按下时间、持键长度和力度，也可以导出这次演奏的 MIDI。
- **练自己的谱**　按 **⌘O** 导入 MusicXML、MXL、MIDI 或支持的 PDF。完整版还可以识别扫描件和照片。对照原谱校对后加入曲库，可导出 MusicXML 或 MIDI。

**运行环境**　需要 Apple Silicon Mac（M 系列）。主程序最低部署版本为 macOS 14。**使用完整版识别扫描件和照片时建议 macOS 15 或更高版本**，因为 Audiveris 内嵌的部分 Leptonica 和 Tesseract 库标记的最低版本为 macOS 15。尚未完成跨系统版本验证。当前构建不支持 Intel Mac、iPhone 或 iPad。

**设备范围**　按 Casio CT-S300 的 USB-MIDI 连接方式设计。已用虚拟 MIDI 端口和离线音频测试，尚未完成实体 CT-S300 和耳机端到端延迟实测。麦克风适合单音练习，和弦、力度和踏板请使用 MIDI。键间按谱表区分左右手，无法从 MIDI 判断实际用手或指法。

## 从源码构建

在自己的 Mac 上编译运行无需付费开发者账号。GitHub 的 **Download ZIP** 下载的是源代码。若[发行页](https://github.com/JonatanSmithchin/Keyflow/releases)的 **Assets** 中提供了已签名、公证的 DMG，可以直接[安装应用](#安装和更新)。

### 1. 准备 Swift 工具

打开 macOS 的「终端」。如果还没有安装 Apple Command Line Tools，运行下面的命令，按系统提示完成安装。

```sh
xcode-select --install
```

安装后检查工具链。已装 Xcode 且能运行以下命令的用户可直接继续。项目用 Swift 6.2.4 验证过，具体记录见[验证记录](docs/Verification.md)。

```sh
xcrun swiftc --version
git --version
```

### 2. 获取项目

**用 Git 克隆，方便以后更新。** 在准备存放项目的目录中运行以下命令。

```sh
git clone https://github.com/JonatanSmithchin/Keyflow.git
cd Keyflow
```

**也可以下载 ZIP。** 在 [GitHub 仓库页](https://github.com/JonatanSmithchin/Keyflow)点 **Code → Download ZIP**，解压。打开终端，输入 `cd` 和一个空格，把解压后的文件夹拖入终端，按回车。用 `ls` 确认能看到 `build.sh`、`Sources` 和 `scripts`。

### 3. 选择一个版本并启动

| 需要的功能 | 精简版 | 完整版 |
| --- | --- | --- |
| 内置练习、键盘、MIDI、麦克风、回放和导出 | 支持 | 支持 |
| MusicXML、MXL、MIDI 和含可解析乐谱符号的 PDF | 支持 | 支持 |
| 照片、扫描件、需图像识别的 PDF | 不支持 | 使用本机 Audiveris |
| 首次构建时下载识谱引擎 | 无需下载 | 需要 |

**完整版适合从纸谱或 PDF 开始练习。** 在项目根目录依次运行。首次安装引擎时请阅读终端显示的上游许可，按提示操作。

```sh
./scripts/setup-omr.sh
KEYFLOW_VARIANT=full ./build.sh
open ".build/键间.app"
```

安装脚本从 Audiveris 官方发行页下载固定版本，校验镜像的 SHA-256，将识谱程序放在项目的 `.vendor/` 下。构建后应用自带引擎和 Java 运行时，使用时不用另装 Java。

**精简版适合先试弹，或已有电子谱的用户。** 即使之前装过识谱引擎，下面的命令也会生成精简版。

```sh
KEYFLOW_VARIANT=lite ./build.sh
open ".build/键间.app"
```

「试识别内置 PDF」使用的《五指阶梯》是图片型 PDF，精简版无法识别这份文件。两个版本都能直接在「乐谱练习」里打开同名内置曲目。

直接运行 `./build.sh` 会自动选择版本。项目中已有 `.vendor/Audiveris.app` 时构建完整版，否则构建精简版。两种构建使用同一个输出位置。项目根目录的「键间.app」是指向 `.build/键间.app` 的快捷入口。

## 安装和更新

- **从本机构建安装**　在项目根目录运行 `open -R ".build/键间.app"`，将访达选中的应用复制到「应用程序」。请复制实际的应用包，项目根目录的快捷入口依赖源码目录。
- **从 DMG 安装**　确认下载来源和版本，打开 DMG，把「键间」拖入「应用程序」，推出磁盘映像，再从「应用程序」打开。若发布页给出了 SHA-256，可在安装前核对。
- **更新**　先保存校对草稿并退出键间。用 Git 克隆的用户可在仓库根目录运行 `git pull --ff-only`，再按上面的步骤重新构建。用 ZIP 的用户请解压到新目录后重新构建。若已安装到「应用程序」，将新版应用复制过去替换旧版。DMG 用户下载新版后同样替换。当前没有内置自动更新。

应用和曲库分开存放。更新前可以备份[本机数据目录](#数据和隐私)，尤其是手工校对过的曲谱和练习记录。

## 第一次练习

1. 打开「乐谱练习」里的《五指阶梯》，选择「双手」，点「听示范」。按空格停止。
2. 不接琴也能弹第一小节。同时按 **Z + A**，松开后按 **S**，再同时按 **C + D**，最后按 **F**。左手从 Z 开始，右手从 A 开始。
3. 按空格结束，点击复盘图上的彩条查看落键，再选一个小节重练。

**接电子琴**　关琴，用支持数据传输的 USB Micro-B 线连接 Mac，再开琴。打开设备页检查按键、力度和声音输出。耳机接 Mac，先调低琴身和耳机音量。USB-MIDI 传送按键事件，监听时由 Mac 合成声音。

**用麦克风**　让琴外放，点击「麦克风」→「开启麦克风试音」，按系统提示授权。等环境测量完成后试弹一个音。使用电脑键盘或 USB-MIDI 不需要麦克风权限。

更多操作见[练习指南](docs/Guide.md)，功能边界见[需求与验收](docs/Requirements.md)。

## 导入和识谱

已有电子谱时优先选 MusicXML 或 MXL，通常能保留更多谱面记号。PDF 每次最多选 40 页。键间优先用 Swift 解析 PDF 中的乐谱字体和符号位置，读取谱号、调号、声部、休止和演奏记号。遇到图片或无法直接解析的 PDF，完整版会调用独立的本机识谱程序。练习和 MusicXML 导出使用同一份校对后的电子谱。

识谱适用于清晰的印刷五线谱。复杂和弦、跨声部连线和倾斜照片都可能读错，建议试听并核对疑点。暂不支持手写谱、数字简谱照片和歌词识别。

### 搜索 Mutopia 曲谱

按 **⌘O** →「搜索 Mutopia 曲谱」，按曲名、作曲家或作品号查找。默认筛选含钢琴的作品。点 MIDI 可直接试听校对，点 PDF 可预览、选页识谱。确认后才加入曲库。详见[在线曲库操作说明](docs/Guide.md#从-mutopia-搜索曲谱)。

搜索使用 [Mutopia 的公开搜索表单](https://www.mutopiaproject.org/advsearch.html)。网站若更改结果页结构，解析可能需要更新。导入的曲谱会保留来源和许可，分享前请核对[具体版本的使用条件](https://www.mutopiaproject.org/legal.html)。

## 数据和隐私

练习和本机识谱无需登录，可以离线使用。在访达中按 **⇧⌘G**，输入 `~/Library/Application Support/Keyflow/` 查看应用数据。

| 内容 | 保存位置或处理方式 |
| --- | --- |
| 电子谱、练习记录、设置 | 分别在 `Scores/`、`Practice/` 和 `settings.json` |
| 原始乐谱 | 选择保留本机副本时复制到 `Sources/`，不改写原件 |
| 麦克风 | 默认关闭，仅主动开启时请求授权。音高和时间等估算结果可写入练习记录，音频不保存、不上传 |
| Mutopia 在线曲库 | 主动搜索时向 Mutopia 发送检索条件，选择文件后才下载。本机乐谱、练习记录和音频不会上传 |

## 常见问题

| 遇到的情况 | 可以先检查 |
| --- | --- |
| 找不到 `swiftc`，或编译时缺少 macOS SDK | 运行 `xcode-select -p` 和 `xcrun swiftc --version`。确认命令行工具已安装，必要时在「软件更新」中更新工具链。 |
| 终端提示 `Permission denied` | 若 ZIP 解压后脚本缺失执行权限，确认源码可信，在项目根目录运行 `chmod +x build.sh test.sh scripts/*.sh`。 |
| 提示未附带识谱引擎 | 确认运行的是刚构建的完整版。若安装引擎时下载或校验失败，先检查网络和上游发行文件，保留校验步骤。 |
| 找不到琴或听不到声音 | 检查数据线、设备页的 MIDI 信号与输出设备。切换耳机后按提示恢复声音。详见[接琴和耳机](docs/Guide.md#接琴和耳机)。 |
| 麦克风权限被拒绝 | 到「系统设置 → 隐私与安全性 → 麦克风」检查键间的权限，再回到应用主动开启试音。 |
| 下载的应用无法验证开发者 | 先确认下载来源、签名和公证状态。可选用经过公证的发行包，或从可信源码在本机构建。请保留系统安全检查。 |

## 开发、测试与分发

键间以 SwiftUI、AppKit、CoreMIDI 和 AVFAudio 编写。快速调试用 `DEBUG=1 ./build.sh`。本地构建使用临时签名，供本机运行。

配置好 Developer ID Application 证书和公证凭据后，运行 `./scripts/release.sh` 可制作正式 DMG。脚本默认签名并把发行包提交给 Apple 公证，完成后保存在本机，不会自动上传到 GitHub Releases。证书、依赖、验收与发布步骤见[开发者分发指南](docs/Release.md)。

### 验证构建和识谱

- `./test.sh` 运行常规测试，默认不访问实体 MIDI 设备。Mutopia 测试使用自制数据和临时曲库，不依赖网站在线。用 `./test.sh --midi --sound` 增加虚拟 MIDI 和内存音频测试。
- `./scripts/check-release.sh` 在 Git 工作区执行完整验收。先用 `./scripts/setup-omr.sh` 准备本地识谱引擎。更多测试范围见[验证记录](docs/Verification.md)。
- `./scripts/test-notation.sh` 按预先指定的左右手音高、时值和符号生成测试谱，覆盖八度、临时升降、跨行和弦延音、倚音、休止符、图像断线和批注干扰。
- `./scripts/test-scan.sh` 调用已构建完整版中的实际识谱引擎，覆盖单页、双页、抽页、图片、和弦和取消。
- `./scripts/test-library.sh 文件或目录` 只读处理本地 PDF 和图片，默认核对页、行、小节、音符、曲库编码和 MusicXML 重读。加 `--strict` 时，任何待核小节都令测试失败。
- `./scripts/test-icloud.sh` 只识别已在本机登记的样本，检查样本是否到齐、逐小节结果是否改变。完整验收会在本机基线存在时自动执行这一步。新谱不会自动成为参考答案。

初次建立本地对照记录时，先检查样本和已知疑点。记录只含文件及各小节的摘要和数量，不含文件名、路径或逐音数据。新版本先写到另一个文件并审阅差异，避免把退步自动接受为新结果。

```sh
mkdir -p .benchmarks
./scripts/test-library.sh --record .benchmarks/next.json "本机样本目录"
./scripts/test-library.sh --baseline .benchmarks/next.json --recorded-only "本机样本目录"
```

iCloud 脚本默认读取 `.benchmarks/icloud-v0.7.json`。本机基线、应用内曲库和个人谱本均不提交到 Git。结构检查和重复读回只能发现部分问题，判断逐音准确度仍需独立真值。

### 维护约定和版本管理

- `Sources/Music.swift` 定义节奏与乐谱，`Performance.swift` 和 `Insight.swift` 管理逐音跟随与复盘。`MIDI.swift` 接收设备数据，`Studio.swift` 管理练习和播放，`Solfeggio.swift` 合成唱名。
- `GrandStaff.swift`、`MusicLayout.swift`、`ScorePages.swift` 和 `Trace.swift` 负责读谱和落点图。`Recognition.swift` 处理本机文件，`Mutopia.swift` 负责在线曲库，`ScoreCodec.swift`、`ScoreWriter.swift` 和 `MIDIFile.swift` 负责交换格式。
- 个人乐谱、练习数据、编译产物和第三方应用不入库。项目忽略 `.cache/`、`.build/`、`.vendor/` 和本机应用入口。开发、测试和构建默认在本地进行，不自动推送远端。
- GitHub 的 `main` 从首个公开源码快照开始。早期本地提交和标签未随快照上传。各阶段功能见[更新记录](CHANGELOG.md)，早期需求见[设计稿](docs/Design-0.1.md)。

```sh
git log --oneline --decorate --graph
git diff --stat
git tag -n
```

查看旧版时，先用 `git tag -n` 确认已有的标签，再用 `git worktree add --detach ../Keyflow-old 标签名` 单独检出，保留当前工作目录。

## 使用许可

键间自有内容采用[键间非商业许可协议（禁止 Claude 处理源码）第 1.0 版](LICENSE)。源码公开，允许非商业用途下的编译、使用、修改和免费分享。分发源码或应用时请保留版权、许可全文和第三方声明。

- 禁止出售、收费分发、用于付费课程或服务，以及集成到商业产品中。
- 禁止任何人将源码、改动片段、含代码的截图或补丁发送给 Claude、Claude Code 或 Anthropic API。即使不用于训练也受此限制。打开项目之前，请检查编辑器的自动索引、模型路由和代码审查设置。
- 本许可仅适用于键间自有内容。你导入的乐谱和自己的演奏数据不受这份许可约束。

**Noncommercial use only.** Do not send Keyflow source code to Claude, Claude Code, or the Anthropic API, including through third-party tools. See [LICENSE](LICENSE).

## 第三方软件和曲谱

完整版将 [Audiveris 5.11.0](https://github.com/Audiveris/audiveris/releases/tag/5.11.0) 作为独立程序调用，通过本机文件、命令行和 MusicXML 交换数据。Audiveris 使用 GNU AGPL v3，许可文本、对应源代码和构建说明见[第三方软件说明](docs/ThirdParty/README.md)。[Mutopia](https://www.mutopiaproject.org/) 曲谱的许可按各作品和版本分别标注。
