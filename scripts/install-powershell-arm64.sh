#!/usr/bin/env bash
set -euo pipefail

if [[ $# -gt 1 || ${1:-} == --help ]]; then
    printf 'Usage: %s [version]\nInstalls stable PowerShell for Linux ARM64 into ~/.local (no sudo).\n' "$0"
    exit "$(( $# > 1 ? 1 : 0 ))"
fi

if [[ $(uname -s) != Linux || $(uname -m) != aarch64 ]]; then
    printf 'This installer requires Linux ARM64 (aarch64).\n' >&2
    exit 1
fi

for tool in curl python3 tar mktemp; do
    command -v "$tool" >/dev/null || { printf 'Missing required command: %s\n' "$tool" >&2; exit 1; }
done

download() {
    curl --fail --show-error --silent --location --proto '=https' --proto-redir '=https' \
        --retry 3 --connect-timeout 20 --max-time 600 "$1" --output "$2"
}

version=${1:-}
if [[ -n $version && ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf 'Expected a stable version such as 7.6.10, without a leading v.\n' >&2
    exit 1
fi

install_root="$HOME/.local/share/powershell"
bin_dir="$HOME/.local/bin"
mkdir -p "$install_root" "$bin_dir"
staging=$(mktemp -d "$install_root/.install-XXXXXXXX")
trap 'rm -rf -- "$staging"' EXIT

if [[ -z $version ]]; then
    download 'https://api.github.com/repos/PowerShell/PowerShell/releases/latest' "$staging/release.json"
    version=$(python3 - "$staging/release.json" <<'PY'
import json
import re
import sys

with open(sys.argv[1]) as source:
    release = json.load(source)
tag = release["tag_name"]
if release["prerelease"] or release["draft"] or not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
    sys.exit("GitHub did not return a stable PowerShell release.")
print(tag[1:])
PY
)
fi

target="$install_root/$version"
link="$bin_dir/pwsh"
if [[ -e $link && ! -L $link ]]; then
    printf 'Refusing to overwrite an existing non-symlink: %s\n' "$link" >&2
    exit 1
fi

verify_runtime() {
    POWERSHELL_INSTALL_VERSION="$version" "$1" -NoLogo -NoProfile -NonInteractive -Command \
        'if ([System.Runtime.InteropServices.RuntimeInformation]::ProcessArchitecture -ne "Arm64") { throw "Expected ARM64 PowerShell" }; if ($PSVersionTable.PSVersion.ToString() -ne $env:POWERSHELL_INSTALL_VERSION) { throw "Unexpected PowerShell version" }; $PSVersionTable.PSVersion.ToString()'
}

if [[ ! -e $target && ! -L $target ]]; then
    archive="powershell-$version-linux-arm64.tar.gz"
    release_url="https://github.com/PowerShell/PowerShell/releases/download/v$version"
    printf 'Downloading PowerShell %s for Linux ARM64...\n' "$version"
    download "$release_url/$archive" "$staging/$archive"
    download "$release_url/hashes.sha256" "$staging/hashes.sha256"
    python3 - "$staging/hashes.sha256" "$staging/$archive" "$archive" <<'PY'
import hashlib
import pathlib
import re
import sys

manifest = pathlib.Path(sys.argv[1]).read_bytes()
# PowerShell releases may publish the manifest as UTF-16 with a BOM.
text = manifest.decode("utf-16" if manifest.startswith((b"\xff\xfe", b"\xfe\xff")) else "utf-8-sig")
hashes = []
for line in text.splitlines():
    match = re.fullmatch(r"([0-9a-fA-F]{64})\s+\*?(.+)", line)
    if match and match[2] == sys.argv[3]:
        hashes.append(match[1].lower())
with open(sys.argv[2], "rb") as archive:
    actual = hashlib.file_digest(archive, "sha256").hexdigest()
if len(hashes) != 1 or hashes[0] != actual:
    sys.exit("PowerShell archive SHA-256 verification failed.")
print("Archive SHA-256 verified.")
PY
    mkdir "$staging/runtime"
    tar --extract --gzip --no-same-owner --file "$staging/$archive" --directory "$staging/runtime"
    chmod u+x "$staging/runtime/pwsh"
    verify_runtime "$staging/runtime/pwsh"
    mv -T -- "$staging/runtime" "$target"
else
    verify_runtime "$target/pwsh"
fi

ln -s -- "$target/pwsh" "$staging/pwsh"
mv -Tf -- "$staging/pwsh" "$link"
printf 'Installed PowerShell %s: %s -> %s/pwsh\n' "$version" "$link" "$target"
case ":$PATH:" in
    *":$bin_dir:"*) ;;
    *) printf 'Add this to your shell profile: export PATH="$HOME/.local/bin:$PATH"\n' ;;
esac
