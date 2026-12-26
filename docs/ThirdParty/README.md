# 本地识谱引擎

键间将 Audiveris 5.11.0 macOS Apple Silicon 版作为独立应用调用。二者经本地文件、命令行和 MusicXML 交换数据。已有 MusicXML、MXL 和 MIDI 不需要这个工具。

- [Audiveris 项目](https://github.com/Audiveris/audiveris)
- [官方发行版与下载](https://github.com/Audiveris/audiveris/releases/tag/5.11.0)
- [本版本完整对应源代码](https://github.com/Audiveris/audiveris/archive/refs/tags/5.11.0.tar.gz)
- [上游版本标签与构建说明](https://github.com/Audiveris/audiveris/tree/5.11.0)
- [随官方安装介质提供的 GNU Affero General Public License 第 3 版](AGPL-3.0.txt)
- 官方镜像 Audiveris-5.11.0-macosx-arm64.dmg SHA-256 为 17491af8b6d40153b031dd1f0815e37213f0999ef23f10586af46706e59b2eb6。

源码构建直接复制上游应用。制作 DMG 时，[分发签名脚本](https://github.com/JonatanSmithchin/Keyflow/blob/main/scripts/sign-macos.sh) 会在副本中重新签署原生可执行文件、Java 运行时和库，并重新封装含原生库的 JAR。此过程保留上游程序逻辑、组件和许可声明，不修改原始下载文件。具体步骤见[发布指南](https://github.com/JonatanSmithchin/Keyflow/blob/main/docs/Release.md)。

识谱可在无网络状态下工作。此版本未安装文字 OCR 语言包，标题与歌词请自行核对。
