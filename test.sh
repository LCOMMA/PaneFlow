#!/bin/bash
# ./test.sh                 Compile and run the suites on synthetic fixtures.
# ./test.sh --self-test     Also run the built app's offscreen interface checks.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
unset CDPATH
cd -P -- "$(dirname -- "$0")"
case "${1:-}" in
    ''|--self-test) ;;
    *) echo 'Usage: ./test.sh [--self-test]' >&2; exit 2 ;;
esac
[[ ! -L .build ]] || { echo 'Refusing to write through a .build symlink.' >&2; exit 1; }
developer="$(/bin/bash ./build.sh --developer-dir)"
export DEVELOPER_DIR="$developer"
# Keep TMPDIR short, even for a source folder nested in a long, localized path.
work="$(mktemp -d "$(getconf DARWIN_USER_TEMP_DIR)pf.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
trap 'exit 130' INT TERM HUP
export TMPDIR="$work/tmp/" CLANG_MODULE_CACHE_PATH="$work/Modules" SWIFT_MODULECACHE_PATH="$work/Modules"
mkdir -p "$TMPDIR" "$CLANG_MODULE_CACHE_PATH" "$work/home"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
run_paneflow_check() {
    ( cd "$work"; HOME="$work/home" CFFIXED_USER_HOME="$work/home" "$@" )
}
run_paneflow_suite() {
    local key="$1"
    shift
    echo "Running $key"
    xcrun --sdk macosx swiftc -target "$(uname -m)-apple-macosx14.0" -sdk "$sdk" -swift-version 5 -parse-as-library \
        -module-cache-path "$CLANG_MODULE_CACHE_PATH" "$@" -o "$work/$key"
    run_paneflow_check "$work/$key"
}
/bin/bash Tests/PrivacyChecks.sh
privacy=(Sources/WindowScope.swift Sources/ScopedAccess.swift Sources/ActionShortcut.swift Tests/PermissionTests.swift)
run_paneflow_suite PermissionLegacyTests "${privacy[@]}"
run_paneflow_suite PermissionLocalTests -D LOCAL_ONLY "${privacy[@]}"
version="$(xcrun --sdk macosx --show-sdk-version)"
major="${version%%.*}"; minor="${version#*.}"; minor="${minor%%.*}"
if (( major > 27 || (major == 27 && minor >= 3) )); then
    run_paneflow_suite PermissionTargetTests -D PF_TARGET_AX "${privacy[@]}"
fi
run_paneflow_suite GeometryTests Sources/Geometry.swift Tests/GeometryTests.swift
run_paneflow_suite WorkspaceTests Sources/Geometry.swift Sources/Workspaces.swift Tests/WorkspaceTests.swift
run_paneflow_suite AttractionTests Sources/Geometry.swift Sources/Attraction.swift Tests/AttractionTests.swift
run_paneflow_suite DropTests Sources/DropFiles.swift Sources/Language.swift Tests/DropTests.swift
run_paneflow_suite DisplayTests Sources/DisplayRules.swift Tests/DisplayTests.swift
run_paneflow_suite SceneTests Sources/SceneRules.swift Tests/SceneTests.swift
run_paneflow_suite LayoutSyncTests Sources/Geometry.swift Sources/Workspaces.swift Sources/LayoutSync*.swift Sources/Language.swift Tests/LayoutSyncTests.swift
run_paneflow_suite SignatureTests Sources/EditSignature.swift Tests/SignatureTests.swift
run_paneflow_suite EditorTests -D EDITOR_TEST Sources/Edit*.swift Sources/Language.swift
if [[ "${1:-}" == --self-test ]]; then
    binary="$PWD/.build/PaneFlow.app/Contents/MacOS/PaneFlow"
    [[ -x "$binary" && ! -L .build/PaneFlow.app ]] || { echo 'Run ./build.sh first.' >&2; exit 1; }
    run_paneflow_check "$binary" --self-test
fi
echo 'All requested tests passed.'
