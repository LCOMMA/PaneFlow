#!/bin/bash
# Run ./build.sh and ./test.sh --self-test first. This script packages a
# locally signed beta. It never uploads, installs, or notarizes a build.
set -euo pipefail
cd -P -- "$(dirname -- "$0")"
root="$PWD"
for dir in .build .build/PaneFlow.app Download; do
    [[ -d "$dir" && ! -L "$dir" ]] || { echo "Missing or unsafe $dir" >&2; exit 1; }
done
for media in windows folders editor; do
    [[ -s Download/$media.mp4 && -s Download/$media.jpg ]] || { echo 'Run xcrun swift Tools/Guides.swift first.' >&2; exit 1; }
done
work="$(mktemp -d "$root/.build/beta.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
trap 'exit 130' INT TERM HUP
export COPYFILE_DISABLE=1
mkdir -p "$work/PaneFlow/Download" "$work/check"
cp -R Sources Assets Tools Tests en.lproj zh-Hans.lproj build.sh test.sh package.sh notarize.sh "Build PaneFlow.command" Info.plist .gitignore LICENSE PRIVACY.md SECURITY.md README.md README.en.md "$work/PaneFlow/"
cp Download/{index.html,Icon.png,PaneFlow.svg,Wordmark.svg,share.png} "$work/PaneFlow/Download/"
if [[ -n "$(find "$work/PaneFlow" .build/PaneFlow.app -type l -print -quit)" ]]; then
    echo "Unexpected symlink in distribution" >&2
    exit 1
fi
(cd .build && /usr/bin/zip -Xqry "$work/PaneFlow-Mac.zip" PaneFlow.app -x '*/.DS_Store' '*/._*')
(cd "$work" && /usr/bin/zip -Xqry PaneFlow-Source.zip PaneFlow -x '*/.DS_Store' '*/._*')
/usr/bin/unzip -qq "$work/PaneFlow-Mac.zip" -d "$work/check"
app="$work/check/PaneFlow.app"
codesign --verify --strict --verbose=2 "$app"
for arch in arm64 x86_64; do
    xcrun lipo -archs "$app/Contents/MacOS/PaneFlow" | tr ' ' '\n' | grep -qx "$arch"
done
"$app/Contents/MacOS/PaneFlow" --self-test
(cd "$work" && shasum -a 256 PaneFlow-Mac.zip PaneFlow-Source.zip > SHA256SUMS.txt)
mv -f "$work/PaneFlow-Mac.zip" "$work/PaneFlow-Source.zip" "$work/SHA256SUMS.txt" Download/
(cd Download && shasum -a 256 -c SHA256SUMS.txt)
