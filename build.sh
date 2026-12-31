#!/bin/bash
# ./build.sh              Universal release for Apple Silicon and Intel
# DEBUG=1 ./build.sh      Unoptimized, native architecture only
# ./build.sh --check      Check the selected SDK and compiler without building
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
unset CDPATH
cd -P -- "$(dirname -- "$0")"
root="$PWD"
case "${1:-}" in
    ''|--check|--developer-dir) ;;
    *) echo 'Usage: ./build.sh [--check]' >&2; exit 2 ;;
esac
[[ "$(uname -s)" == Darwin ]] || { echo '请在 Mac 上编译。 / Build on a Mac.' >&2; exit 1; }
# A long, localized source path can make xcrun abort before invoking swift.
# Use the user's private macOS temporary directory, independently of project depth.
tempbase="$(getconf DARWIN_USER_TEMP_DIR)"
[[ "$tempbase" == /* && -d "$tempbase" && -w "$tempbase" ]] || {
    echo '系统临时目录不可写。 / The macOS temporary directory is unavailable.' >&2; exit 1;
}
export TMPDIR="${tempbase%/}/"
# Standalone Command Line Tools can lack the SwiftUI @State macro. If Xcode is
# already installed but not selected, use it for this process only. Never run
# xcode-select --switch or override an explicit choice in DEVELOPER_DIR.
developer="$(xcode-select -p 2>/dev/null || true)"
standard=/Applications/Xcode.app/Contents/Developer
if [[ -z "${DEVELOPER_DIR:-}" && ( -z "$developer" || "$developer" == /Library/Developer/CommandLineTools ) && -x "$standard/usr/bin/xcodebuild" ]]; then
    developer="$standard"
fi
export DEVELOPER_DIR="$developer"
if [[ -z "$developer" ]] ||
   ! version="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null)" ||
   [[ ! "$version" =~ ^[0-9]+([.][0-9]+)*$ || "${version%%.*}" -lt 26 ]] ||
   ! sdk="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null)" ||
   ! xcrun --sdk macosx --find swiftc >/dev/null 2>&1; then
    echo "当前 macOS SDK / Selected macOS SDK: ${version:-—}" >&2
    echo '编译需要 macOS 26 或更新版 SDK。请安装并打开 Xcode 26 或更高版本，在「设置 → 位置」中选择对应命令行工具。' >&2
    echo 'Building requires the macOS 26+ SDK. Install and open Xcode 26 or later, then select its Command Line Tools in Settings → Locations.' >&2
    exit 1
fi
# Test the selected tools, rather than rejecting every standalone release.
if [[ "$developer" == /Library/Developer/CommandLineTools ]] &&
   ! xcrun --sdk macosx swiftc -sdk "$sdk" -target "$(uname -m)-apple-macosx14.0" -swift-version 5 -typecheck - \
        <<< 'import SwiftUI; struct PaneFlowCheck { @State var enabled = false }' >/dev/null 2>&1; then
    echo '独立命令行工具未通过 SwiftUI 检查。请打开完整版 Xcode 26 或更高版本，并在「设置 → 位置」中选择对应的命令行工具。' >&2
    echo 'The standalone tools failed the SwiftUI check. Open full Xcode 26 or later and select its Command Line Tools in Settings → Locations.' >&2
    exit 1
fi
if [[ "${1:-}" == --developer-dir ]]; then
    printf '%s\n' "$developer"
    exit 0
fi
if [[ "${1:-}" == --check ]]; then
    echo "macOS SDK $version · $(uname -m)"
    exit 0
fi
for input in Info.plist en.lproj/InfoPlist.strings zh-Hans.lproj/InfoPlist.strings Assets/Icon.png Assets/Mark.svg Assets/Wordmark.svg Tools/Icon.swift; do
    [[ -f "$input" ]] || { echo "Missing $input" >&2; exit 1; }
done
plutil -lint Info.plist en.lproj/InfoPlist.strings zh-Hans.lproj/InfoPlist.strings
[[ ! -L .build ]] || { echo 'Refusing to write through a .build symlink.' >&2; exit 1; }
mkdir -p .build
stage="$(mktemp -d "$root/.build/package.XXXXXXXX")"
dest="$root/.build/PaneFlow.app"
app="$stage/PaneFlow.app"
scratch=
cleanup() {
    if [[ -n "$scratch" ]]; then rm -rf -- "$scratch"; fi
    if [[ -d "$stage/previous.app" && ! -e "$dest" ]]; then
        mv "$stage/previous.app" "$dest" || return
    fi
    rm -rf -- "$stage"
}
trap cleanup EXIT
trap 'exit 130' INT TERM HUP
scratch="$(mktemp -d "${TMPDIR}pf.XXXXXXXX")"
export TMPDIR="$scratch/" CLANG_MODULE_CACHE_PATH="$stage/Modules" SWIFT_MODULECACHE_PATH="$stage/Modules"
bin="$app/Contents/MacOS"
resources="$app/Contents/Resources"
mkdir -p "$TMPDIR" "$CLANG_MODULE_CACHE_PATH" "$bin" "$resources"
export COPYFILE_DISABLE=1
export MACOSX_DEPLOYMENT_TARGET=14.0
cp -X Info.plist "$app/Contents/Info.plist"
for language in en zh-Hans; do
    mkdir -p "$resources/$language.lproj"
    cp -X "$language.lproj/InfoPlist.strings" "$resources/$language.lproj/"
done
cp -X Assets/Mark.svg Assets/Wordmark.svg Assets/Icon.png "$resources/"
if [[ -f LICENSE && ! -L LICENSE ]]; then
    cp -X LICENSE "$resources/LICENSE"
fi
xcrun --sdk macosx swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" Tools/Icon.swift "$stage/AppIcon.iconset"
iconutil --convert icns --output "$resources/AppIcon.icns" "$stage/AppIcon.iconset"

archs=(arm64 x86_64)
optimization=(-O -whole-module-optimization)
if [[ "${DEBUG:-0}" == 1 ]]; then
    archs=("$(uname -m)")
    optimization=(-Onone -D DEBUG)
fi
slices=()
for arch in "${archs[@]}"; do
    echo "正在编译 / Building PaneFlow for $arch"
    output="$stage/PaneFlow-$arch"
    xcrun --sdk macosx swiftc -parse-as-library -swift-version 5 -module-name PaneFlow \
        -sdk "$sdk" -target "$arch-apple-macosx14.0" -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
        -file-prefix-map "$root=." -debug-prefix-map "$root=." \
        "${optimization[@]}" Sources/*.swift -o "$output"
    slices+=("$output")
done
if [[ "${#slices[@]}" -eq 1 ]]; then
    mv "${slices[0]}" "$bin/PaneFlow"
else
    xcrun lipo -create "${slices[@]}" -output "$bin/PaneFlow"
fi
chmod 755 "$bin/PaneFlow"
for arch in "${archs[@]}"; do xcrun lipo -archs "$bin/PaneFlow" | tr " " "\n" | grep -qx "$arch"; done
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"

# Leave the last valid bundle in place until its replacement has passed verification.
if [[ -e "$dest" || -L "$dest" ]]; then
    [[ ! -L "$dest" && -d "$dest" && "$(plutil -extract CFBundleIdentifier raw -o - "$dest/Contents/Info.plist")" == org.paneflow.Mac ]] || {
        echo 'Refusing to overwrite an unrelated .build/PaneFlow.app.' >&2; exit 1;
    }
    mv "$dest" "$stage/previous.app"
fi
mv "$app" "$dest"
echo "Ready: .build/PaneFlow.app ($(xcrun lipo -archs "$dest/Contents/MacOS/PaneFlow"))"
