# 键间 · Keyflow

在 Mac 上跟谱练琴、循环练习几小节、回听错漏，或直接在键盘上比较和弦。图书里有《车尔尼 599》全 100 首和两本和声教材。没有电子琴也能用电脑键盘和屏幕琴键试弹。

[安装](#从源码构建) · [更新](#更新) · [第一次练习](#第一次练习) · [练习指南](docs/Guide.md) · [更新记录](CHANGELOG.md)

**仅限非商业使用。** 禁止把源码或片段交给 Claude、Claude Code 或 Anthropic API 处理，包括通过第三方工具转交。请先确认 Agent 和编辑器的模型设置符合[许可](LICENSE)。

## 从源码构建

**复制这段话给安装 Agent**

> 请按 https://github.com/JonatanSmithchin/Keyflow 的 README 在这台 Mac 上安装键间。默认安装精简版到当前用户的「应用程序」，需要识别照片或扫描件时才选完整版。先检查系统和工具链，遇到已有安装时不要直接覆盖。完成后核验应用签名，告诉我版本号、安装路径和启动命令。

需要 **Apple Silicon Mac（M 系列）、macOS 14 或更高版本**，以及 Apple Command Line Tools 或 Xcode。无需付费开发者账号。缺少编译工具时运行 `xcode-select --install`，完成系统安装提示后再继续。

| 版本 | 适合的任务 | 安装方式 |
| --- | --- | --- |
| 精简版 | 跟练、复盘、和弦学习、MIDI、麦克风单音练习，导入 MusicXML、MXL、MIDI 和部分含乐谱符号的 PDF | 直接运行下方命令 |
| 完整版 | 精简版全部功能，加上照片、扫描件和图片型 PDF 识别 | 将下方 `variant=lite` 改为 `variant=full`，建议 macOS 15 或更高版本 |

### 首次安装

在终端一次执行整个代码块。在仓库根目录运行会使用当前源码，在其他目录运行会克隆到新的 `Keyflow` 文件夹。安装过程中无需 `sudo`。

```bash
(
  set -eu
  variant=lite
  if [ "$(uname -s)-$(uname -m)" != Darwin-arm64 ] || [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]; then
    echo "需要 Apple Silicon Mac、原生 arm64 终端和 macOS 14 或更高版本。" >&2
    exit 1
  fi
  xcode-select -p >/dev/null
  xcrun --sdk macosx --show-sdk-path
  xcrun swiftc --version
  app="$HOME/Applications/键间.app"
  for existing in "$app" "/Applications/键间.app"; do
    if [ -e "$existing" ] || [ -L "$existing" ]; then
      printf '已有 %s，请按 README 的更新步骤操作。\n' "$existing" >&2
      exit 1
    fi
  done
  if [ ! -f mac/Keyflow.entitlements ] || [ ! -f Sources/Studio.swift ]; then
    git clone --depth 1 https://github.com/JonatanSmithchin/Keyflow.git Keyflow
    cd Keyflow
  fi
  if [ "$variant" = full ]; then
    ./scripts/setup-omr.sh
  fi
  BUILD="$HOME/Applications" KEYFLOW_VARIANT="$variant" ./build.sh
  test -x "$app/Contents/MacOS/Keyflow"
  codesign --verify --deep --strict "$app"
  if [ "$variant" = full ]; then
    test -x "$app/Contents/Helpers/Audiveris.app/Contents/MacOS/Audiveris"
  fi
  version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
  printf '已安装键间 %s (%s)\n%s\n' "$version" "$variant" "$app"
)
```

**看到版本号和安装路径后即可启动**，也可以从访达的个人「应用程序」文件夹打开「键间」。

```sh
open "$HOME/Applications/键间.app"
```

完整版首次安装会下载并校验 [Audiveris 5.11.0](https://github.com/Audiveris/audiveris/releases/tag/5.11.0)。出现许可提示时由使用者阅读并决定是否接受。引擎自带 Java。下载、许可或校验未通过时请停止安装并报告原因。

## 更新

先保存校对草稿，退出键间。确认要替换的是 `~/Applications/键间.app` 后，在之前克隆的 **Keyflow 仓库根目录**执行。完整版仍需把 `variant=lite` 改为 `variant=full`。

```bash
(
  set -eu
  variant=lite
  git pull --ff-only
  if [ "$variant" = full ]; then ./scripts/setup-omr.sh; fi
  BUILD="$HOME/Applications" KEYFLOW_VARIANT="$variant" ./build.sh
  codesign --verify --deep --strict "$HOME/Applications/键间.app"
  plutil -extract CFBundleShortVersionString raw "$HOME/Applications/键间.app/Contents/Info.plist"
)
```

如果原应用装在系统的 `/Applications`，可在更新源码后用 `KEYFLOW_VARIANT=lite ./build.sh` 构建，再用访达将 `.build/键间.app` 复制到原位置。完整版先运行 `./scripts/setup-omr.sh`，构建时使用 `KEYFLOW_VARIANT=full`。

## 第一次练习

打开后可以先自由弹奏。电子琴、电脑键盘和屏幕琴键都能试弹，不计分，也不保存练习记录。「自动跟谱」找到位置后按顺序跟随，允许局部重弹。想换段时手动翻谱或点「重新定位」。右上角「4 行大谱」可以收起工具和屏幕琴键。进入后可选 3、4、5 行，也可以打开「放大当前行」。

想听一行乐句，点这一行左侧的 ▶。播完这一行会自动停止，原来的练习范围和位置都会保留。点另一行的 ▶ 可以直接换行听。

1. 打开「乐谱练习」里的《五指阶梯》，选「双手」，点「听示范」。
2. 听完后点「开始练习」，落下第一个音才开始计时。第一小节依次弹 **Z + A**、**S**、**C + D**、**F**。加号表示同时按下，弹完一组先松手。
3. 按空格结束练习，接着就能自由弹奏。想看刚才的表现时，点「复盘」。

**[练车尔尼 599](docs/Guide.md#图书与车尔尼-599)**　点「图书」→「车尔尼 599」→ 曲号，直接进入「乐谱练习」。精简版和完整版都能离线练习全 100 首，支持原谱跟随、单行示范、分手与合手、选段连练及复盘。点「读原书」可以翻阅 [1893 年版和曲目目录](docs/Books/README.md)。
4. 点顶部「和弦学习」，第一课先弹中央 C（**A**），再弹低一个八度的 C（**Z**），最后同时按 **Z + A**。想直接搭三和弦，选奥雷姆的书，点「跳至章节」→「第 VIII 章」。

**[跟书学和弦](docs/Guide.md#和弦学习)**　按原书顺序学完奥雷姆的 30 章和柴可夫斯基的导言与 34 章，也可按书、章、课跳转。每课配中文讲解、跟弹和自测，点「读原书」打开内置英文教材的对应页。想从终止式往回学，可选「从难到易（倒序）」。原来的 **F → Dm** 在「自由对比」里。[查看章节和页码](docs/HarmonyBooks/README.md)

**练自己的谱**　按 **⌘O** 导入乐谱，也能[搜索 Mutopia 曲谱](docs/Guide.md#从-mutopia-搜索曲谱)。识谱后点「确认并下一处」跳到下一个疑点，最后一处仍可修改。保存后从「校对本节」回改。照片和扫描件可能读错，请对照原谱核对。

**接琴或用麦克风**　USB-MIDI 支持和弦、力度和踏板。只想听 Mac 发声时，打开「Mac 发声」，把琴身音量旋钮调到最低。麦克风适合单音练习，需要主动开启。详见[接琴和耳机](docs/Guide.md#接琴和耳机)。

## 常见问题

| 遇到的情况 | 处理方式 |
| --- | --- |
| 找不到 Swift 或 macOS SDK | 检查 `xcode-select -p` 和 `xcrun swiftc --version`，安装或更新 Apple Command Line Tools。 |
| 有同名源码目录 | 进入已克隆的 Keyflow 根目录再执行安装。保留已有修改，拉取失败时先检查 `git status`。 |
| 下载 ZIP 后无法直接打开应用 | ZIP 包里是源码。解压后进入根目录执行安装。若缺少执行权限，核对来源后运行 `chmod +x build.sh scripts/setup-omr.sh`。 |
| 「试识别内置 PDF」提示缺少引擎 | 该 PDF 是图片型文件，需要完整版。精简版可直接打开内置曲目《五指阶梯》。 |
| 验证签名失败 | 保留错误信息并停止启动。请勿关闭系统安全检查。 |

## 数据与许可

练习和识谱可以离线使用。曲谱、设置和练习记录单独保存在 `~/Library/Application Support/Keyflow/`，更新应用时保留该目录。麦克风音频不保存、不上传。主动搜索 Mutopia 时会发送检索条件，选择曲谱后才下载。

键间自有内容适用[非商业许可协议](LICENSE)。免费分享时请保留版权、许可全文和第三方声明。内置公版教材的版本及来源见[车尔尼 599](docs/Books/README.md)和[两本和声教材](docs/HarmonyBooks/README.md)。Audiveris 适用 GNU AGPL v3，见[第三方软件说明](docs/ThirdParty/README.md)。Mutopia 曲谱按各作品和版本的许可使用。

**Noncommercial use only.** Do not submit Keyflow source code to Claude, Claude Code, or the Anthropic API.

[验证记录](docs/Verification.md) · [开发者分发指南](docs/Release.md) · [调性分析的验证范围](docs/Tonality.md)
