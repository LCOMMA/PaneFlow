#!/bin/bash
# Explicit release-only path. Never uses a development certificate as a substitute.
# --check only inspects local tools and identities. --submit sends a signed
# ZIP to Apple's notary service with a previously configured Keychain profile.
# LOCAL_ONLY=1 chooses the sandboxed edition throughout this workflow.
set -euo pipefail
cd -P -- "$(dirname -- "$0")"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
case "${1:---check}" in
  --check|--submit) ;;
  *) echo "Usage: ./notarize.sh [--check | --submit]" >&2; exit 2;;
esac
case "${LOCAL_ONLY:-0}" in
  0) product=PaneFlow; bundle=org.paneflow.Mac; entitlements=Tools/Distribution.entitlements; archive=PaneFlow-Mac.zip ;;
  1) product='PaneFlow Local'; bundle=org.paneflow.Mac.Local; entitlements=Tools/Local.entitlements; archive=PaneFlow-Local-Mac.zip ;;
  *) echo 'LOCAL_ONLY must be either 0 or 1.' >&2; exit 2 ;;
esac
xcrun -f notarytool >/dev/null
xcrun -f stapler >/dev/null
plutil -lint "$entitlements"
identities="$(security find-identity -v -p codesigning | awk '/"Developer ID Application: /{print $2}')"
count="$(printf '%s\n' "$identities" | awk 'NF {n++} END{print n+0}')"
if [[ "$count" == 0 ]]; then
  echo "没有可用的 Developer ID Application 证书及私钥。 / No valid Developer ID Application signing identity. No submission made." >&2
  exit 3
fi
identity="${PANEFLOW_SIGNING_ID:-}"
if [[ "$count" == 1 && -z "$identity" ]]; then identity="$identities"; fi
if ! printf '%s\n' "$identities" | grep -Fxq -- "$identity" || [[ -z "$identity" ]]; then
  echo "请指定用于分发的证书指纹。 / Set PANEFLOW_SIGNING_ID to one Developer ID Application fingerprint." >&2
  exit 4
fi
echo "本机签名身份可用。 / Distribution identity available. Notary service access is checked only on submission."
if [[ "${1:---check}" == "--check" ]]; then exit 0; fi
profile="${PANEFLOW_NOTARY_PROFILE:?Set a notarytool keychain profile name. Do not pass passwords.}"
DEBUG=0 ./build.sh
./test.sh
".build/$product.app/Contents/MacOS/PaneFlow" --self-test
out="$(mktemp -d "$PWD/.build/notary.XXXXXXXX")"
app="$out/$product.app"
ditto --norsrc --noextattr ".build/$product.app" "$app"
[[ "$(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" == "$bundle" ]] || {
    echo "Unexpected app identity for $product." >&2; exit 1;
}
codesign --force --sign "$identity" --timestamp --options runtime --entitlements "$entitlements" "$app"
codesign --verify --all-architectures --strict --verbose=2 "$app"
codesign -dv --verbose=4 "$app" 2>&1 | grep -q '^Authority=Developer ID Application: '
echo "签名版本仅保存在 / Staged in: $out"
ditto -c -k --keepParent "$app" "$out/submission.zip"
xcrun notarytool submit "$out/submission.zip" --keychain-profile "$profile" --wait --no-progress --output-format json > "$out/result.json"
status="$(plutil -extract status raw -o - "$out/result.json")"
if [[ "$status" != Accepted ]]; then
    echo "Apple status: $status. Check the submission ID in result.json. No release exported." >&2
    exit 5
fi
xcrun stapler staple "$app"
xcrun stapler validate "$app"
ditto -c -k --keepParent "$app" "$out/$archive"
mkdir "$out/check"
ditto -x -k "$out/$archive" "$out/check"
final="$out/check/$product.app"
codesign --verify --all-architectures --strict --verbose=2 "$final"
xcrun stapler validate "$final"
syspolicy_check distribution "$final"
spctl --assess --type execute --verbose=4 "$final"
"$final/Contents/MacOS/PaneFlow" --self-test
(cd "$out"; shasum -a 256 "$archive" > SHA256SUMS.txt)
echo "公证与本机分发检查通过。 / Verified distribution archive: $out/$archive"
echo "未发布。 / The public website and beta archive have not been changed."
