#!/usr/bin/env python3
"""Compare the real score reader and key estimates with independent DCML labels.

See docs/Tonality.md for editions, licenses, the split and the scoring convention.
Only --fetch can access the network. Neither a score nor a label is bundled.
"""
import argparse
import collections
import csv
import hashlib
import json
import re
import subprocess
import tempfile
from fractions import Fraction
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUILD = ROOT / ".build"
CORPUS = BUILD / "tonal-real"
UNKNOWN = -1
GROUPS = ["dev", "review", "test", "related", "holdout", "baroque"]
SOURCES = [
    (r"\d+-\d", "BeethovenLv", "beethoven_piano_sonatas"),
    (r"K\d+-\d", "MozartWA", "mozart_piano_sonatas"),
    (r"op37a0[128]", "TchaikovskyPI", "tchaikovsky_seasons"),
    (r"BWV80[67]_0[5-9]_(?:Bour?ree_I{1,2}|Gigue)", "BachJS", "bach_en_fr_suites"),
    (r"n0[17]", "SchumannR", "schumann_kinderszenen"),
    (r"op54n03|op65n06", "GriegE", "grieg_lyric_pieces"),
    (r"l075-03_suite_clair", "DebussyC", "debussy_suite_bergamasque"),
]


def tsv(path):
    with path.open(encoding="utf-8", newline="") as stream:
        return list(csv.DictReader(stream, delimiter="\t"))


def resource(url, path, digest, fetch):
    if path.exists():
        data = path.read_bytes()
    elif fetch:
        data = subprocess.check_output([
            "curl", "--fail", "--silent", "--show-error", "--proto", "=https",
            "--max-time", "60", "--retry", "2", "--max-filesize", "12000000", url,
        ])
    else:
        raise SystemExit(f"缺少 {path}。参见 docs/Tonality.md，可用 --fetch 获取公开测试资料。")
    if hashlib.sha256(data).hexdigest() != digest:
        raise SystemExit(f"{path.name} 与已验证版本不一致，停止比较。")
    if not path.exists():
        path.write_bytes(data)


def prepare(item, fetch):
    name = item["id"]
    url = item["url"]
    for pattern, composer, corpus in SOURCES:
        if re.fullmatch(pattern, name) and re.fullmatch(
            r"https://www\.mutopiaproject\.org/ftp/" + composer + r"/[\w./-]+\.(pdf|mid)", url
        ):
            break
    else:
        raise ValueError("非法样本标识或乐谱来源")
    score = CORPUS / (name + Path(url).suffix)
    resource(url, score, item["score_sha256"], fetch)
    base = f"https://raw.githubusercontent.com/DCMLab/{corpus}/main"
    for table in ("measures", "harmonies"):
        path = CORPUS / f"{name}.{table}.tsv"
        resource(f"{base}/{table}/{path.name}", path, item[table + "_sha256"], fetch)
    return score


def local_code(tonic, minor, label):
    # DCML local keys are relative to the global one. Resolve nested local
    # keys from right to left, changing the scale at each step. Applied
    # chords in other columns are intentionally ignored.
    for part in reversed(label.split("/")):
        numeral = part.lstrip("b#")
        degree = "I II III IV V VI VII".split().index(numeral.upper())
        scale = [0, 2, 3, 5, 7, 8, 10] if minor else [0, 2, 4, 5, 7, 9, 11]
        tonic = (tonic + scale[degree] + part.count("#") - part.count("b")) % 12
        minor = numeral.islower()
    return tonic + 12 * minor


def reference(name):
    measures = tsv(CORPUS / f"{name}.measures.tsv")
    labels = tsv(CORPUS / f"{name}.harmonies.tsv")
    global_key = labels[0]["globalkey"]
    tonic = ("C.D.EF.G.A.B".index(global_key[0].upper())
             + global_key.count("#") - global_key.count("b", 1)) % 12
    minor = global_key.islower()
    positions = [(int(x["mc"]), Fraction(x["mc_onset"])) for x in labels]
    # A pickup may start with a rest. Require the first label to be in
    # force by the first midpoint, without extending a later key backwards.
    first_midpoint = (1, Fraction(measures[0]["act_dur"]) / 2)
    if (positions[0] > first_midpoint or positions != sorted(positions)
            or any(x["globalkey"] != global_key for x in labels)):
        raise ValueError(f"{name} 标注不连续或有多个全曲主调")
    keys = []
    cursor = 0
    for i, bar in enumerate(measures, 1):
        if int(bar["mc"]) != i:
            raise ValueError(f"{name} 的原谱小节序号不连续")
        midpoint = (i, Fraction(bar["act_dur"]) / 2)
        while cursor + 1 < len(labels) and positions[cursor + 1] <= midpoint:
            cursor += 1
        keys.append(local_code(tonic, minor, labels[cursor]["localkey"]))
    return tonic + 12 * minor, keys


def transitions(keys):
    previous = UNKNOWN
    result = []
    for bar, key in enumerate(keys, 1):
        if key == UNKNOWN:
            continue
        if previous not in (UNKNOWN, key):
            result.append((bar, previous, key))
        previous = key
    return result


def ordered_pairs(predicted, expected, tolerance):
    # Sequence alignment. Match in chronological order, maximizing the
    # number of moves first, then minimizing total absolute bar error.
    # Separate queues by key pair would allow an outward and return move
    # to cross and both score when the two passages are actually reversed.
    width = len(expected) + 1
    previous = [(0, 0)] * width
    steps = []
    for bar, source, target in predicted:
        row = [(0, 0)]
        step = bytearray(width)
        for j, (arrival, before, after) in enumerate(expected, 1):
            best = previous[j]
            if row[-1] > best:
                best = row[-1]
                step[j] = 1
            distance = abs(bar - arrival)
            if distance <= tolerance and source == before and target == after:
                hits, offset = previous[j - 1]
                candidate = (hits + 1, offset - distance)
                if candidate > best:
                    best = candidate
                    step[j] = 2
            row.append(best)
        steps.append(step)
        previous = row
    result = []
    i, j = len(predicted), len(expected)
    while i and j:
        step = steps[i - 1][j]
        if step == 2:
            result.append((predicted[i - 1][0], expected[j - 1][0]))
        if step != 1:
            i -= 1
        if step != 0:
            j -= 1
    return result[::-1]


def paired_bars(predicted, expected, tolerance):
    return (bar for _, bar in ordered_pairs(predicted, expected, tolerance))


def matches(predicted, expected, tolerance):
    return len(ordered_pairs(predicted, expected, tolerance))


def lengths(expected, count):
    # Classify each reference after one-to-one matching on the full list.
    # A short source or destination makes both borders of a brief excursion
    # hard to detect. These bins describe duration, not musical importance.
    starts = [1] + [bar for bar, _, _ in expected] + [count + 1]
    for a, b, c in zip(starts, starts[1:], starts[2:]):
        shorter = min(b - a, c - b)
        yield b, ("short" if shorter <= 2 else "three" if shorter == 3 else "long")


def display_counts(item, global_key, truth):
    expected = transitions(truth)
    cues = item["shown"]
    if [x[0] for x in cues] != sorted({x[0] for x in cues}):
        raise ValueError("界面转调提示缺失顺序或有重复")
    count = collections.Counter(shown=len(cues), labels=len(expected),
                                hits=matches(cues, expected, 2))
    if item["lesson_home"] != UNKNOWN:
        count.update(home=1, home_ok=int(item["lesson_home"] == global_key))
    for first, last, key in item["lesson_regions"]:
        if not 1 <= first <= last <= len(truth):
            raise ValueError("示例使用了越界的谱段")
        # Only a strict majority of the selected written measures qualifies.
        # Ties, mixed readings without a majority and other keys count as misses.
        correct = truth[first - 1:last].count(key) * 2 > last - first + 1
        count.update(lessons=1, lessons_ok=int(correct))
    return count


def report(group, records):
    print(f"\n{group}  小节命中  内部命中/候选/标注 (±2)  界面命中/提示  读谱待核")
    totals = {"baseline": collections.Counter(), "regions": collections.Counter()}
    displayed = collections.Counter()
    for item in records:
        name = item["id"]
        global_key, truth = reference(name)
        expected = transitions(truth)
        shown = display_counts(item, global_key, truth)
        displayed.update(shown)
        for method, total in totals.items():
            keys = item[method]
            if len(keys) != len(truth):
                raise ValueError(f"{name} 读谱和标注小节数不符，禁止截断或跳过")
            predicted = transitions(keys)
            correct = sum(a == b for a, b in zip(keys, truth))
            pairs = ordered_pairs(predicted, expected, 2)
            paired = {bar for _, bar in pairs}
            hits = [matches(predicted, expected, n) for n in range(2)] + [len(paired)]
            for bar, span in lengths(expected, len(truth)):
                total[span] += 1
                total[span + "_ok"] += int(bar in paired)
            total.update(global_ok=int(item[method + "_global"] == global_key), bars=len(keys),
                         correct=correct, unknown=keys.count(UNKNOWN), predicted=len(predicted),
                         true=len(expected), exact=hits[0], one=hits[1], two=hits[2])
            if method == "regions":
                if item["modulations"] != len(predicted):
                    raise ValueError(f"{name} 内部转调计数与逐小节结果不符")
                clear = set(item["clear"])
                total.update(clear=len(clear), clear_ok=sum(bar in clear for bar, _ in pairs))
                print(f"{name:20} {correct:3}/{len(keys):3}    "
                      f"{hits[2]:2}/{len(predicted):2}/{len(expected):2}            "
                      f"{shown['hits']:2}/{shown['shown']:2}          {item['flagged']}")
    for method, t in totals.items():
        p, r = t["predicted"], t["true"]
        hit = t["two"]
        print(f"{method}  主调 {t['global_ok']}/{len(records)}  逐小节 {t['correct']}/{t['bars']} "
              f"({t['correct']/t['bars']:.1%})  未判 {t['unknown']}  转调 0/±1/±2 命中 "
              f"{t['exact']}/{t['one']}/{hit}  候选 {p}  标注 {r}  "
              f"误报 {p-hit}  漏报 {r-hit}  P {hit/max(1,p):.1%}  R {hit/max(1,r):.1%}  "
              f"F1 {2*hit/max(1,p+r):.1%}")
        print(f"按标注前后较短一侧分组 (±2)  1–2 小节 {t['short_ok']}/{t['short']}  "
              f"3 小节 {t['three_ok']}/{t['three']}  至少 4 小节 {t['long_ok']}/{t['long']}")
        if method == "regions":
            print(f"内部转入段倾向明显 {t['clear']} 处，前后调性与位置在 ±2 小节内匹配 {t['clear_ok']} 处")

    d = displayed
    print(f"实际显示  命中 {d['hits']}  提示 {d['shown']}  标注 {d['labels']}  "
          f"误报 {d['shown']-d['hits']}  漏报 {d['labels']-d['hits']}"
          + ("" if d["shown"] else "  未给出判断"))
    print(f"和弦示例自动选调  全曲 {d['home']} 次  不符 {d['home']-d['home_ok']}  "
          f"可见分段 {d['lessons']} 次  不符 {d['lessons']-d['lessons_ok']}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fetch", action="store_true", help="仅补齐清单中缺失的公版谱与分析表")
    parser.add_argument("--group", choices=GROUPS + ["all"], default="all")
    args = parser.parse_args()
    CORPUS.mkdir(parents=True, exist_ok=True)
    groups = GROUPS if args.group == "all" else [args.group]
    items = [x for x in tsv(ROOT / "tests/TonalityCorpus.tsv") if x["group"] in groups]
    if {x["group"] for x in items} != set(groups) or len({x["id"] for x in items}) != len(items):
        raise ValueError("缺少分析分组或乐章编号重复")
    scores = [prepare(x, args.fetch) for x in items]
    # Use the app sources, excluding only its entry point. Build and read
    # from a private scratch directory, with no embedded OCR engine.
    sources = sorted(p for p in (ROOT / "Sources").glob("*.swift") if p.name != "Main.swift")
    flags = ["-D", "HAS_HARMONY"] if ROOT / "Sources/Harmony.swift" in sources else []
    print("核对和弦学习实际选调" if flags else "按可靠大调判定自动选调资格，当前分支未合入和弦模块")
    with tempfile.TemporaryDirectory(dir=BUILD) as scratch:
        exe = Path(scratch) / "TonalityBenchmark"
        subprocess.run(["swiftc", "-target", "arm64-apple-macosx14.0", "-module-cache-path",
                        ROOT / ".cache", "-j", "5", "-whole-module-optimization", *flags, *sources,
                        ROOT / "tests/TonalityBenchmark.swift", "-o", exe], check=True)
        lines = subprocess.check_output([exe, *scores], cwd=scratch).splitlines()
    records = [json.loads(line) for line in lines]
    if [x["id"] for x in records] != [x["id"] for x in items]:
        raise ValueError("基准结果缺失或顺序异常")
    for group in groups:
        report(group, [row for row, x in zip(records, items) if x["group"] == group])


if __name__ == "__main__":
    main()
