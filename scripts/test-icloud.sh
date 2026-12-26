#!/bin/bash
# Scores and reference digests live on this Mac only. New sheets aren't
# added automatically. Missing or changed reference sheets must fail.
set -eu
cd "$(dirname "$0")/.."
ref=".benchmarks/icloud-v0.7.json"
library="$HOME/Library/Mobile Documents/com~apple~CloudDocs/乐谱"
if [ ! -r "$ref" ]; then
    echo "找不到本机对照记录 ${ref}。先用 scripts/test-library.sh 测试并确认新记录。"
    exit 2
fi
if [ ! -d "$library" ]; then
    echo "找不到 iCloud 云盘的乐谱文件夹。"
    exit 2
fi
exec ./scripts/test-library.sh --baseline "$ref" --v07-accents --recorded-only "$library" "$@"
