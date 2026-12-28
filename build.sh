#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
BUILD="${BUILD:-.build}"
variant="${KEYFLOW_VARIANT:-auto}"
case "$variant" in
    auto) if [ -d .vendor/Audiveris.app ]; then variant=full; else variant=lite; fi ;;
    full|lite) ;;
    *) echo "KEYFLOW_VARIANT 仅支持 auto、full 或 lite" >&2; exit 2 ;;
esac
if [ "$variant" = full ] && [ ! -d .vendor/Audiveris.app ]; then
    echo "完整版缺少 Audiveris。请先运行 ./scripts/setup-omr.sh" >&2
    exit 2
fi
# Keep the last successful build until the new one has passed verification.
# Never copy over an existing bundle, which can leave a stale helper in lite.
mkdir -p "$BUILD" .cache
target="$BUILD/键间.app"
if [ -L "$target" ] || { [ -e "$target" ] && [ ! -f "$target/Contents/MacOS/Keyflow" ]; }; then
    echo "无法安全替换 ${target}，请另选 BUILD 目录。" >&2
    exit 1
fi
work=$(mktemp -d "$BUILD/.keyflow.XXXXXXXX")
cleanup() {
    if [ -d "$work/old.app" ] && [ ! -e "$target" ]; then mv "$work/old.app" "$target" || return; fi
    rm -rf "$work"
}
trap cleanup EXIT
APP="$work/键间.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp mac/Info.plist "$APP/Contents/"
cp LICENSE "$APP/Contents/Resources/LICENSE"
cp docs/Guide.md "$APP/Contents/Resources/练习指南.md"
mkdir -p "$APP/Contents/Resources/HarmonyBooks"
cp docs/HarmonyBooks/{Orem-1916.pdf,Tchaikovsky-1900.pdf,README.md} "$APP/Contents/Resources/HarmonyBooks/"
mkdir -p "$APP/Contents/Resources/Books/Czerny599"
cp docs/Books/{Czerny-599-1893.pdf,README.md} "$APP/Contents/Resources/Books/"
for number in {1..100}; do
    printf -v score '%03d.json' "$number"
    cp "docs/Books/Czerny599/$score" "$APP/Contents/Resources/Books/Czerny599/"
done
cp mac/AppIcon.icns "$APP/Contents/Resources/"
cp tests/Fixtures/duet.pdf "$APP/Contents/Resources/五指阶梯.pdf"
opt=(-O)
if [ "${DEBUG:-0}" = 1 ]; then opt=(-Onone); fi
swiftc "${opt[@]}" -target arm64-apple-macosx14.0 -module-cache-path .cache -j 5 -whole-module-optimization -o "$APP/Contents/MacOS/Keyflow" Sources/*.swift
if [ "$variant" = full ]; then
    mkdir -p "$APP/Contents/Helpers" "$APP/Contents/Resources/ThirdParty"
    ditto .vendor/Audiveris.app "$APP/Contents/Helpers/Audiveris.app"
    cp docs/ThirdParty/{AGPL-3.0.txt,README.md} "$APP/Contents/Resources/ThirdParty/"
else
    echo "精简构建已支持可解析内嵌符号的 PDF。扫描件和图片识别需执行 ./scripts/setup-omr.sh 并重建应用"
fi
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
if [ -d "$target" ]; then mv "$target" "$work/old.app"; fi
mv "$APP" "$target"
echo "$target"
# Convenient Finder entry for the default local build. Respect existing files.
if [ "$BUILD" = .build ] && [ ! -e "键间.app" ] && [ ! -L "键间.app" ]; then
    ln -s ".build/键间.app" "键间.app"
fi
