#!/bin/bash
# Install Audiveris in the project only. Keep the upstream copy for future builds.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .vendor
name="Audiveris-5.11.0-macosx-arm64.dmg"
image="$PWD/.vendor/$name"
sha=17491af8b6d40153b031dd1f0815e37213f0999ef23f10586af46706e59b2eb6
# The upstream app is ad hoc signed. Check the original code directory as
# well as the integrity of its sealed resources before reusing a cache.
verify_helper() {
    local digest
    codesign --verify --deep --strict "$1"
    digest=$(codesign -dvvv "$1" 2>&1 | awk -F= '/^CandidateCDHashFull sha256=/{print $2}')
    if [ "$digest" != 710c5a45f2216c89091bb8421ab110a6ed9aa52e6e972ae584e313a3cf97a20b ]; then
        echo "识谱引擎与固定版本不一致。请将旧版 .vendor/Audiveris.app 移走后重试。" >&2
        exit 1
    fi
}
if [ -d .vendor/Audiveris.app ]; then
    verify_helper .vendor/Audiveris.app
    echo "本机已有校验通过的 Audiveris 5.11.0"
    exit 0
fi
if [ ! -f "$image" ]; then
    curl --fail --location --proto '=https' --proto-redir '=https' --retry 3 \
        "https://github.com/Audiveris/audiveris/releases/download/5.11.0/$name" -o "$image.part"
    printf '%s  %s\n' "$sha" "$image.part" | shasum -a 256 -c -
    mv "$image.part" "$image"
else
    printf '%s  %s\n' "$sha" "$image" | shasum -a 256 -c -
fi
work=$(mktemp -d "$PWD/.vendor/prepare.XXXXXXXX")
mounted=0
cleanup() {
    if [ "$mounted" = 1 ]; then hdiutil detach "$work/mount" || return; fi
    rm -rf "$work"
}
trap cleanup EXIT
mkdir "$work/mount"
echo "请阅读并接受磁盘映像中显示的上游许可协议以继续。"
hdiutil attach -nobrowse -readonly -mountpoint "$work/mount" "$image"
mounted=1
ditto "$work/mount/Audiveris.app" "$work/Audiveris.app"
verify_helper "$work/Audiveris.app"
mv "$work/Audiveris.app" .vendor/Audiveris.app
