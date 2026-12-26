#!/bin/bash
# Build a complete Keyflow disk image. Only --local may use ad hoc signatures.
set -euo pipefail
cd "$(dirname "$0")/.."
die() { echo "发布中止：$*" >&2; exit 1; }
usage() {
    cat <<'HELP'
./scripts/release.sh          制作完整版，签名并提交 Apple 公证，验证后输出至 dist/
./scripts/release.sh --check  预检工具、开发者证书及公证凭据，不上传
./scripts/release.sh --local  用临时签名测试完整版 DMG，仅供本机验证，输出至 dist/local/
可选环境变量 KEYFLOW_SIGN_IDENTITY（证书全名或 SHA-1）、KEYFLOW_NOTARY_PROFILE（默认 Keyflow）。
不会创建 Git 标签或自动上传 GitHub。首次配置见 docs/Release.md。
HELP
}
[ "$#" -le 1 ] || { usage >&2; exit 2; }
mode="${1-}"
case "$mode" in
    "") ;;
    --local|--check) ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac
[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || die "需要在 Apple Silicon Mac 的原生终端运行。"
for tool in swiftc python3; do xcrun --find "$tool" >/dev/null || die "请安装 Apple 命令行工具。"; done
plutil -lint mac/Info.plist mac/*.entitlements
profile="${KEYFLOW_NOTARY_PROFILE:-Keyflow}"
if [ "$mode" = --local ]; then
    identity=--local-only
    echo "本机演练，不会使用开发者证书或提交 Apple。请勿分发此磁盘映像。"
else
    for tool in notarytool stapler; do xcrun --find "$tool" >/dev/null || die "缺少 ${tool}。"; done
    identity=$(./scripts/sign-macos.sh --resolve-identity "${KEYFLOW_SIGN_IDENTITY:-}") ||
        die "请参照 docs/Release.md 配置签名。"
    xcrun notarytool history --keychain-profile "$profile" >/dev/null ||
        die "无法验证公证凭据或连接 Apple。请检查网络与钥匙串配置 ${profile}。"
    if [ "$mode" = --check ]; then
        echo "发布工具、签名身份和公证凭据预检通过。"
        exit 0
    fi
fi

version=$(plutil -extract CFBundleShortVersionString raw mac/Info.plist)
build=$(plutil -extract CFBundleVersion raw mac/Info.plist)
bundle=$(plutil -extract CFBundleIdentifier raw mac/Info.plist)
[[ "$version" =~ ^[0-9]+(\.[0-9]+){1,2}$ && "$build" =~ ^[0-9]+$ ]] || die "请检查应用版本和构建号。"
output="$PWD/dist"
name="Keyflow-$version-$build-arm64"
volume="键间 Keyflow"
if [ "$mode" = --local ]; then
    output="$output/local"
    name="$name-LOCAL-ONLY"
    volume="键间 本机测试"
elif [ -e "$output/$name.dmg" ] || [ -e "$output/$name.dmg.sha256" ]; then
    die "已有同版正式产物，请检查现有文件或递增 CFBundleVersion。"
fi
./scripts/setup-omr.sh
mkdir -p "$output"
work=$(mktemp -d "$output/.stage.XXXXXXXX")
mounted=0
cleanup() {
    # Never recurse into a mounted volume if detaching failed.
    if [ "$mounted" = 1 ]; then hdiutil detach "$work/mount" || return; fi
    rm -rf "$work"
}
trap cleanup EXIT
app="$work/image/键间.app"
image="$work/$name.dmg"
echo "构建完整版 $version ($build)…"
KEYFLOW_VARIANT=full DEBUG=0 BUILD="$work/image" ./build.sh
[ -x "$app/Contents/Helpers/Audiveris.app/Contents/MacOS/Audiveris" ] || die "缺少识谱引擎。"
./scripts/sign-macos.sh "$app" "$identity"
ln -s /Applications "$work/image/Applications"
hdiutil create -quiet -format UDZO -fs HFS+ -volname "$volume" -srcfolder "$work/image" "$image"
if [ "$mode" != --local ]; then
    codesign --sign "$identity" --timestamp --identifier "$bundle.dmg" "$image"
    codesign --verify --strict "$image"
fi
hdiutil verify -quiet "$image"
mkdir "$work/mount"
mount_image() {
    hdiutil attach -quiet -nobrowse -noautoopen -readonly -mountpoint "$work/mount" "$image"
    mounted=1
}
unmount_image() {
    hdiutil detach -quiet "$work/mount"
    mounted=0
}
mount_image
installed="$work/mount/键间.app"
[ "$(readlink "$work/mount/Applications")" = /Applications ] || die "缺少应用程序快捷方式。"
codesign --verify --deep --strict --all-architectures "$installed"
cmp LICENSE "$installed/Contents/Resources/LICENSE" || die "磁盘映像中键间许可缺失或不一致。"
cmp docs/ThirdParty/AGPL-3.0.txt "$installed/Contents/Resources/ThirdParty/AGPL-3.0.txt" ||
    die "磁盘映像中 Audiveris 许可缺失或不一致。"
echo "从只读 DMG 验证 PDF、JPEG 和 PNG 识谱…"
./scripts/test-scan.sh "$installed" clean
unmount_image

if [ "$mode" != --local ]; then
    old_mask=$(umask)
    umask 077
    mkdir -p "$output/logs"
    result="$output/logs/$name-$(basename "$work").json"
    echo "向 Apple 提交 DMG 并等待公证结果…"
    code=0
    xcrun notarytool submit "$image" --keychain-profile "$profile" \
        --wait --output-format json --no-progress >"$result" || code=$?
    request=$(plutil -extract id raw "$result" 2>/dev/null) || request=""
    status=$(plutil -extract status raw "$result" 2>/dev/null) || status=""
    if [[ "$request" =~ ^[[:xdigit:]-]{36}$ ]]; then
        echo "公证请求 ${request}，状态 $status"
        xcrun notarytool log "$request" --keychain-profile "$profile" "$output/logs/$request.json" ||
            echo "暂时无法获取公证日志。可稍后用请求编号查询。" >&2
    else
        die "未取得有效的公证请求编号。请检查 $result"
    fi
    [ "$code" -eq 0 ] && [ "$status" = Accepted ] || die "公证未通过，详见 $output/logs/"
    umask "$old_mask"
    xcrun stapler staple "$image"
    xcrun stapler validate "$image"
    codesign --verify --strict "$image"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$image"
    mount_image
    spctl --assess --type execute --verbose=2 "$installed"
    unmount_image
fi

# Do not expose a final filename or checksum until all checks succeeded.
(cd "$work" && shasum -a 256 "$name.dmg" > "$name.dmg.sha256")
mv "$image" "$output/$name.dmg"
mv "$image.sha256" "$output/$name.dmg.sha256"
if [ "$mode" = --local ]; then echo "演练通过。仅供本机测试，未公证。"; else echo "已签名、公证并通过 Gatekeeper 评估。"; fi
printf '%s\n' "$output/$name.dmg" "$output/$name.dmg.sha256"
