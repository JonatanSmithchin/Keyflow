#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
if [ ! -d .vendor/Audiveris.app ]; then
    echo "完整识谱验收需要项目目录内的 Audiveris。可用 ./scripts/setup-omr.sh 准备依赖。"
    exit 2
fi
# Optional, local reference editions. Fail early on unreadable inputs.
args=(--midi --sound)
for file in "${KEYFLOW_REFERENCE_SCORE:-}" "${KEYFLOW_REFERENCE_NAVIGATION:-}" "${KEYFLOW_REFERENCE_LIBRARY:-}"; do
    if [ -n "$file" ] && [ ! -r "$file" ]; then
        echo "无法读取指定的实谱验收文件 $file" >&2
        exit 2
    fi
done
if [ -n "${KEYFLOW_REFERENCE_SCORE:-}" ]; then
    args+=(--reference "$KEYFLOW_REFERENCE_SCORE")
fi
if [ -n "${KEYFLOW_REFERENCE_NAVIGATION:-}" ]; then
    args+=(--navigation "$KEYFLOW_REFERENCE_NAVIGATION")
fi
swift format lint --strict --configuration .swift-format --recursive --parallel Sources tests
KEYFLOW_VARIANT=full BUILD=.build DEBUG=0 ./build.sh
./test.sh "${args[@]}"
./scripts/test-transport.sh
./scripts/test-listening.sh --sound
./scripts/test-notation.sh
./scripts/test-scan.sh
# Extra files must match an existing baseline digest. A supplied file
# never makes a missing benchmark optional.
if [ -n "${KEYFLOW_REFERENCE_LIBRARY:-}" ]; then
    ./scripts/test-icloud.sh "$KEYFLOW_REFERENCE_LIBRARY"
elif [ -f .benchmarks/icloud-v0.7.json ]; then
    ./scripts/test-icloud.sh
fi
plutil -lint .build/键间.app/Contents/Info.plist
codesign --verify --deep --strict .build/键间.app
git diff --check
git fsck --no-progress
