#!/bin/bash
# Sign a staged copy in place. Never run this on the upstream Audiveris bundle.
set -euo pipefail
if [ "$#" -ne 2 ]; then
    echo "Usage: $0 PATH_TO_KEYFLOW.app 'Developer ID Application: … (TEAMID)'|SHA1|--local-only" >&2
    echo "       $0 --resolve-identity NAME_OR_SHA1_OR_EMPTY" >&2
    exit 2
fi
root="$(cd "$(dirname "$0")/.." && pwd)"

# Xcode's Python handles ZIP entries without extracting archive paths, and
# inspects file headers rather than assuming executable bits or extensions.
exec /usr/bin/python3 - "$root" "$1" "$2" <<'PY'
import io
import os
import plistlib
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

root, app = map(Path, sys.argv[1:3])
identity = sys.argv[3]


def resolve_identity(wanted):
    identities = subprocess.check_output(
        ["/usr/bin/security", "find-identity", "-v", "-p", "codesigning"], text=True
    )
    matches = {
        sha for sha, name in re.findall(r'([0-9A-Fa-f]{40})\s+"(Developer ID Application: [^"]+)"', identities)
        if not wanted or wanted == name or wanted.upper() == sha.upper()
    }
    if len(matches) != 1:
        sys.exit("需要唯一有效且带私钥的 Developer ID Application 证书。有多张时请指定 KEYFLOW_SIGN_IDENTITY。")
    return matches.pop()


if sys.argv[2] == "--resolve-identity":
    print(resolve_identity(identity))
    sys.exit(0)
if app.is_symlink() or not (app / "Contents/MacOS/Keyflow").is_file():
    sys.exit("请提供独立的键间.app 发布副本。")
app = app.resolve()
helper = app / "Contents/Helpers/Audiveris.app"
runtime = helper / "Contents/runtime"
main_entitlements = root / "mac/Keyflow.entitlements"
jvm_entitlements = root / "mac/Audiveris.entitlements"

sign_flags = ["--force"]
verify_flags = ["--verify", "--strict", "--all-architectures"]
local = identity == "--local-only"
if local:
    print("仅本机测试：使用临时签名，不能作为公开发行版。", file=sys.stderr)
    sign_flags += ["--sign", "-", "--timestamp=none"]
else:
    if not (identity.startswith("Developer ID Application: ") or re.fullmatch(r"[0-9A-Fa-f]{40}", identity)):
        sys.exit("签名需提供 Developer ID Application 证书全名或 SHA-1。")
    sign_flags += ["--sign", resolve_identity(identity), "--timestamp"]
    verify_flags += ["-R=anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"]


def sign(path, entitlements=None):
    # Ad hoc signatures have no Team ID. Local JVM launchers cannot pass
    # library validation when loading libjli. Always harden release builds.
    hardened = [] if local and entitlements == jvm_entitlements else ["--options", "runtime"]
    args = ["--entitlements", entitlements] if entitlements else []
    subprocess.run(["/usr/bin/codesign", *sign_flags, *hardened, *args, path], check=True)
    subprocess.run(["/usr/bin/codesign", *verify_flags, path], check=True)


# The FAT magic 0xcafebabe is also used by Java class files.
magics = {bytes.fromhex(x) for x in (
    "feedface", "cefaedfe", "feedfacf", "cffaedfe",
    "cafebabe", "bebafeca", "cafebabf", "bfbafeca",
)}


def sign_archive(data, label):
    # Audiveris 5.11 ships JNA, Leptonica and Tesseract native code in JARs.
    # Repack only affected archives. Do not invalidate signed Java archives.
    with zipfile.ZipFile(io.BytesIO(data)) as src:
        updates = {}
        for entry in src.infolist():
            name = entry.filename
            if entry.is_dir() or name.endswith(".class"):
                continue
            if name.lower().endswith((".jar", ".zip")):
                nested = sign_archive(src.read(entry), label + "/" + name)
                if nested is not None:
                    updates[entry] = nested
                continue
            with src.open(entry) as stream:
                if stream.read(4) not in magics:
                    continue
            with tempfile.TemporaryDirectory() as tmp:
                binary = Path(tmp) / Path(name).name
                binary.write_bytes(src.read(entry))
                print(f"签名 {label} / {name}", flush=True)
                sign(binary)
                updates[entry] = binary.read_bytes()
        if not updates:
            return None
        if any(re.match(r"META-INF/([^/]+\.(SF|RSA|DSA|EC)|SIG-[^/]+)$", n, re.I) for n in src.namelist()):
            sys.exit(f"无法安全重打包带有 Java 签名的归档 {label}")
        output = io.BytesIO()
        with zipfile.ZipFile(output, "w") as dest:
            dest.comment = src.comment
            for entry in src.infolist():
                dest.writestr(entry, updates[entry] if entry in updates else src.read(entry))
        return output.getvalue()


# codesign signs each bundle's CFBundleExecutable when sealing that bundle.
# Do not separately sign these files or give JVM entitlements to libraries.
bundles = [(app, main_entitlements)]
if helper.exists():
    bundles = [(runtime, None), (helper, jvm_entitlements)] + bundles
executables = set()
for bundle, entitlements in bundles:
    if bundle.is_symlink() or not (bundle / "Contents/Info.plist").is_file():
        sys.exit(f"缺少完整的嵌套组件 {bundle}")
    info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
    executables.add(bundle / "Contents/MacOS" / info["CFBundleExecutable"])
    if entitlements:
        subprocess.run(["/usr/bin/plutil", "-lint", "-s", entitlements], check=True)

for directory, _, files in os.walk(app):
    for filename in files:
        path = Path(directory) / filename
        if path.is_symlink() or path in executables or filename.endswith(".class"):
            continue
        if path.suffix.lower() in (".jar", ".zip"):
            updated = sign_archive(path.read_bytes(), filename)
            if updated is not None:
                path.write_bytes(updated)
            continue
        with path.open("rb") as stream:
            if stream.read(4) not in magics:
                continue
        jvm = path.parent == runtime / "Contents/Home/bin" and filename in ("java", "keytool")
        sign(path, jvm_entitlements if jvm else None)

for bundle, entitlements in bundles:
    sign(bundle, entitlements)
subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", "--all-architectures", app], check=True)
PY
