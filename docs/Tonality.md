# 调性分析的实谱验证

**可以对照全曲、手动选段和谱面上的调号变化。** 两组未参与预测参数调整的乐章中，全曲主调判对 9/10，内部逐小节判对 544/746（72.9%）。允许前后两小节误差时，22 个转调候选只匹配到 30 处标注中的 4 处。因此本期不在谱上标推测的转调位置、方向或次数。没有提示也可能发生了转调。

## 如何看结果

在「乐谱练习」里打开与「五线谱」并列的「调性分析」。有练习选段时，先显示该范围，可切回全曲。调性根据全部声部的书写音高、时值、低音及调号估计。时值按小节分配，连音延续部分不重复计起音。复盘可单独分析实弹音高。以下实谱统计只评估谱面分析。

- 「按调号分段」只按谱面小节线处的换调号分段。小节内的变化可在调号菜单核对到拍。没有可分的段就只显示概览。
- 查看一段会重新分析那一段，内部推测只用于降低置信度。点选色带、切标签或关闭和弦示例均保留练习范围。只有「练这段」会改选并回到五线谱。
- 只有当前范围「倾向明显」的大调可自动沿用到和弦示例。少于四小节、局部判断冲突或待核对小节达到四分之一时，有调名也只作参考。小调或证据不足时可主动用 C 大调试一试。

## 复现

在 Apple 芯片的 Mac 上用 Swift 工具链、Python 3 和 curl，从仓库根目录执行下列命令。常规测试与度量测试不下载评测谱。

~~~sh
./test.sh
python3 tests/TonalityMetricTests.py
python3 scripts/benchmark-tonality.py --fetch
python3 scripts/benchmark-tonality.py
python3 scripts/benchmark-tonality.py --group holdout
~~~

只有 `--fetch` 会补齐缺失的公开资料。其余运行直接读取 `.build/tonal-real`。脚本按[清单](../tests/TonalityCorpus.tsv)检查乐谱、分析表和小节表的 SHA-256。缺文件、摘要变化或小节数不符时停止。仓库不含这些谱件和标注。合入和弦模块的工作树还会实际调用 `HarmonyContext.suggestedKey`。调性分支单独运行时按相同的可靠大调条件检查。

## 怎样比较

1. 用应用的 `Recognition.inspect`、`Recognition.read` 重新读取 28 份 PDF 和 2 份 MIDI（`20-1`、`op54n03`）。按书写顺序比较，不展开反复。只比较能逐小节对齐的文件，不截短两端凑数。筛选时舒曼 `n05` 读出 25 小节而参考为 19，斯卡拉蒂 K.11 读出 29 小节而参考为 28，均未入表。结果不能代表所有导入文件的成功率。基准涵盖读谱与调性估计两个环节，读谱疑点仍计入统计。
2. 用 [DCML 标注规范](https://dcmlab.github.io/standards/build/html/reference/reference.html)中的 `globalkey` 核对主调。按原谱小节序号 `mc` 取实际时长中点时生效的 `localkey`。嵌套级数从右向左解析。主音与大小调均相同才算命中，等音同算。未判小节计入分母。副属和弦本身不产生参考边界。
3. 局部调性改变记作一次有方向的变化。跳过未判位置后与上次已判的调性比较。前调、后调都要对，分别统计同小节、±1、±2 小节。预测与参考按时间严格递增、一对一匹配，先求最多命中，再求总偏移最小。度量在 `cebbffe` 冻结，重算旧组时命中数不变。
4. 在全量匹配完成后，按每个参考位置两侧较短一段的长度分组，保留快速往返及短段。每小节一个标签无法反映拍内的多次变化。局部调性是一种分析标注，不能把短暂主音化都视作已建立的新调。见 [Hutchinson §22.2](https://musictheory.pugetsound.edu/mt21c/TonicizationVersusModulation.html)。

## 全部候选与首次验证

以下采用 `8b1a465` 冻结的预测参数。跟踪 24 个大小调状态，结合终止、相邻小节和连续短句的证据。`a45cc16` 调整可见范围及和弦示例的置信度，保留内部候选。表中误报与漏报按 ±2 小节计算。共 30 个乐章，4,138 小节。

| 组别 | 主调 | 逐小节 | 标注 | 候选 | 同小节 | ±1 | ±2 | 误报 | 漏报 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| dev · 开发 | 8/8 | 1,334/1,403 | 45 | 41 | 20 | 28 | 33 | 8 | 12 |
| review · 诊断 | 7/7 | 923/1,043 | 30 | 30 | 9 | 13 | 16 | 14 | 14 |
| test · 后续诊断 | 4/4 | 470/626 | 98 | 63 | 46 | 49 | 50 | 13 | 48 |
| related · 同一奏鸣曲 | 1/1 | 307/320 | 7 | 5 | 4 | 5 | 5 | 0 | 2 |
| holdout · 首次独立测试 | 5/5 | 358/492 | 21 | 14 | 1 | 1 | 1 | 13 | 20 |
| baroque · 首次独立测试 | 4/5 | 186/254 | 9 | 8 | 0 | 3 | 3 | 5 | 6 |

前四组均已看过。`review` 在 `0cd49f6` 首轮匹配 8/40 个候选，共 30 处标注。`test` 在 `0ed3a14` 首轮主调 3/4、逐小节 395/626，18 个候选命中 5/98，误报 13、漏报 93。此后用于分析连续短句，仍保留全部 98 处。即使改进后，柴科夫斯基《一月》仍为 3 个候选、0/17 命中。`related` 的莫扎特 K.457 第三乐章和 `review` 的第一乐章来自同一首奏鸣曲。

`holdout` 包含德彪西、格里格和舒曼，首次运行于 `8b1a465`。`baroque` 的五个乐章来自巴赫两部组曲，首次运行于 `35ff972`。两组均未用于再调预测参数。观察结果后收窄了界面和和弦选调范围，所以后者的复测只能视作回归检查。

### 短段、较长段与旧方法

左三列以匹配数 / 标注数表示。右两列复现 `87d7964` 的四小节窗口，遇到谱面换调号提前切开。旧方法的候选数从相邻窗口调性变化计算，旧界面没有声称这些都是转调。

| 组别 | 1–2 小节 | 3 小节 | 至少 4 小节 | 旧逐小节 | 旧命中 / 候选 |
|---|---:|---:|---:|---:|---:|
| dev | 0/2 | 2/2 | 31/41 | 875/1,403 | 20/150 |
| review | 0/4 | 2/4 | 14/22 | 566/1,043 | 9/139 |
| test | 45/70 | 0/4 | 5/24 | 316/626 | 20/94 |
| related | — | — | 5/7 | 211/320 | 3/27 |
| holdout | 0/3 | 0/2 | 1/16 | 278/492 | 9/58 |
| baroque | 0/2 | — | 3/7 | 151/254 | 6/36 |

两组独立测试中，旧方法逐小节命中 429/746（57.5%），94 个候选命中 15 处，误报 79、漏报 15。新方法提高了逐小节命中率，转调误报降至 18 处，漏报却升至 26 处。即使两侧都至少有四小节，也只匹配了 4/23。巴赫 BWV 806 的第二首布列舞曲把 A 小调误判为 C 大调，置信度不足，未自动用于示例。

## 实际界面与和弦示例

早期预览 `35ff972` 要求转调两侧都有证据。只有开发组显示一处且命中，两组独立测试都没有显示一处。仅看转入段时，`baroque` 有两处「倾向明显」且匹配，无法同时确认前一调和分界。交付版移除全部推测分界，零条代表未给出判断，无法计算提示精确率。

下表核对 `a45cc16` 和联合审核版 `bb50880` 的实际界面数据。合入同键声部处理改动的 `b6e80f3` 复测结果相同。按每份全曲和每个可点开的原谱分段各检查一次。全曲沿用的调性须与主调一致，分段须在参考小节中占严格多数，平票计错。这个指标只核对示例用调，不能证明整段都在同一调内。

| 组别 | 提示 | 命中 | 误报 | 漏报 | 全曲自动沿用 | 分段自动沿用 | 沿用不符 |
|---|---:|---:|---:|---:|---:|---:|---:|
| dev | 0 | 0 | 0 | 45 | 0 | 3 | 0 |
| review | 0 | 0 | 0 | 30 | 0 | 1 | 0 |
| test | 0 | 0 | 0 | 98 | 0 | 0 | 0 |
| related | 0 | 0 | 0 | 7 | 0 | 0 | 0 |
| holdout | 0 | 0 | 0 | 21 | 0 | 0 | 0 |
| baroque | 0 | 0 | 0 | 9 | 1 | 0 | 0 |

预览时，`19-1` 第 1–50 小节和 `op54n03` 第 71–123 小节各有一次错误沿用。前者原先由推测分界产生，现用手动范围重查。后者也检查谱面分段。两处都改为「仅供参考」，不自动带入示例。[实谱回归](../tests/TonalityBenchmark.swift)保留这两个检查。五次沿用样本很少，不能推断任意手动选段的准确率。

### 950 × 650 窗口检查

- 内置《五指阶梯》全曲显示 C 大调和一个和弦入口，无空列表。
- 贝多芬第一奏鸣曲第三乐章共 77 小节。点开第 43–77 小节，仅标「换调号」。关闭和弦示例仍在该段，练习范围保持全曲。按「练这段」才切回五线谱并选中第 43–77 小节。
- 柴科夫斯基《二月》预选第 9 小节后进入，显示「调性不明确」，仍可打开示例。回五线谱继续保留第 9 小节。

## 材料与出处

[Mutopia Project](https://www.mutopiaproject.org/) 的历史版公版作品用于本地读谱测试。具体输入及摘要见[清单](../tests/TonalityCorpus.tsv)。参见[贝多芬奏鸣曲](https://www.mutopiaproject.org/cgibin/make-table.cgi?collection=beetson&preview=1)、莫扎特 [K.309](https://www.mutopiaproject.org/cgibin/piece-info.cgi?id=1379) 与 [K.457](https://www.mutopiaproject.org/cgibin/piece-info.cgi?id=356)、[柴科夫斯基《四季》](https://www.mutopiaproject.org/cgibin/make-table.cgi?searchingfor=Tchaikovsky+The+Seasons)、[德彪西](https://www.mutopiaproject.org/cgibin/piece-info.cgi?id=1778)、格里格 [Op.54](https://www.mutopiaproject.org/cgibin/piece-info.cgi?id=2014) 与 [Op.65](https://www.mutopiaproject.org/cgibin/piece-info.cgi?id=781)、舒曼 [第 1 首](https://www.mutopiaproject.org/cgibin/piece-info.cgi?id=354) 与 [第 7 首](https://www.mutopiaproject.org/cgibin/piece-info.cgi?id=504)、巴赫英国组曲 [BWV 806](https://www.mutopiaproject.org/cgibin/piece-info.cgi?id=85) 与 [BWV 807](https://www.mutopiaproject.org/cgibin/piece-info.cgi?id=82)。

参考标注只使用 DCML 的 `measures`、`harmonies` 表，引用与许可见各项目说明及 [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/)。对应仓库为[贝多芬](https://github.com/DCMLab/beethoven_piano_sonatas)、[莫扎特](https://github.com/DCMLab/mozart_piano_sonatas)、[柴科夫斯基](https://github.com/DCMLab/tchaikovsky_seasons)、[德彪西](https://github.com/DCMLab/debussy_suite_bergamasque)、[格里格](https://github.com/DCMLab/grieg_lyric_pieces)、[舒曼](https://github.com/DCMLab/schumann_kinderszenen)、[巴赫](https://github.com/DCMLab/bach_en_fr_suites)。

数据及标注方法见 [Hentschel、Neuwirth 与 Rohrmeier，2021](https://doi.org/10.5334/tismir.63)、[Hentschel 等，2024](https://doi.org/10.18061/emr.v18i1.8903) 和 [Hentschel 等，2025](https://doi.org/10.1038/s41597-025-04976-z)。
