#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
if [ ! -d .vendor/Audiveris.app ]; then
    echo "完整识谱验收需要项目目录内的 Audiveris。可用 ./scripts/setup-omr.sh 准备依赖。"
    exit 2
fi
swift format lint --strict --configuration .swift-format --recursive --parallel Sources tests
KEYFLOW_VARIANT=full BUILD=.build DEBUG=0 ./build.sh
./test.sh --midi --sound
./scripts/test-transport.sh
./scripts/test-listening.sh --sound
./scripts/test-notation.sh
./scripts/test-scan.sh
if [ -f .benchmarks/icloud-v0.7.json ]; then
    ./scripts/test-icloud.sh
fi
plutil -lint .build/键间.app/Contents/Info.plist
codesign --verify --deep --strict .build/键间.app
git diff --check
git fsck --no-progress
