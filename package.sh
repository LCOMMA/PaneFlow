#!/bin/bash
# Run ./build.sh, LOCAL_ONLY=1 ./build.sh, and ./test.sh --self-test first.
# Neither app is installed, uploaded or notarized here.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
unset CDPATH
cd -P -- "$(dirname -- "$0")"
root="$PWD"
for dir in .build .build/PaneFlow.app '.build/PaneFlow Local.app' Download; do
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
if [[ -n "$(find "$work/PaneFlow" .build/PaneFlow.app '.build/PaneFlow Local.app' -type l -print -quit)" ]]; then
    echo "Unexpected symlink in distribution" >&2
    exit 1
fi
package_edition() {
    local product="$1" bundle="$2" archive="$3" entitlements="$4"
    local app="$work/check/$product.app" arch key expected actual
    (cd .build && /usr/bin/zip -Xqry "$work/$archive" "$product.app" -x '*/.DS_Store' '*/._*')
    /usr/bin/unzip -qq "$work/$archive" -d "$work/check"
    codesign --verify --all-architectures --strict --verbose=2 "$app"
    [[ "$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" == "$bundle" ]] || {
        echo "Unexpected app identity in $archive" >&2; exit 1;
    }
    for key in CFBundleVersion CFBundleShortVersionString; do
        [[ "$(plutil -extract "$key" raw -o - "$app/Contents/Info.plist")" == "$(plutil -extract "$key" raw -o - Info.plist)" ]] || {
            echo "Rebuild $product before packaging." >&2; exit 1;
        }
    done
    expected="$(plutil -convert xml1 -o - "$entitlements")"
    for arch in arm64 x86_64; do
        xcrun lipo "$app/Contents/MacOS/PaneFlow" -verify_arch "$arch"
        codesign --display --arch "$arch" --verbose=4 "$app" 2>&1 | grep 'flags=.*runtime' >/dev/null || {
            echo "Missing hardened runtime for $product ($arch)." >&2; exit 1;
        }
        actual="$(codesign --display --arch "$arch" --entitlements - --xml "$app" 2>/dev/null | plutil -convert xml1 -o - -)"
        [[ "$actual" == "$expected" ]] || {
            echo "Entitlement mismatch for $product ($arch)." >&2; exit 1;
        }
    done
    "$app/Contents/MacOS/PaneFlow" --self-test
}
package_edition PaneFlow org.paneflow.Mac PaneFlow-Mac.zip Tools/Distribution.entitlements
package_edition 'PaneFlow Local' org.paneflow.Mac.Local PaneFlow-Local-Mac.zip Tools/Local.entitlements
(cd "$work" && /usr/bin/zip -Xqry PaneFlow-Source.zip PaneFlow -x '*/.DS_Store' '*/._*')
(cd "$work" && shasum -a 256 PaneFlow-Mac.zip PaneFlow-Local-Mac.zip PaneFlow-Source.zip > SHA256SUMS.txt)
mv -f "$work/PaneFlow-Mac.zip" "$work/PaneFlow-Local-Mac.zip" "$work/PaneFlow-Source.zip" "$work/SHA256SUMS.txt" Download/
(cd Download && shasum -a 256 -c SHA256SUMS.txt)
