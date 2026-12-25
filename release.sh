#!/bin/bash
# Builds verified files. GitHub publication is a separate, explicit step.
set -euo pipefail
cd "$(dirname "$0")"
profile="${NOTARY_PROFILE:-dachsniff}"
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
out="$PWD/build/release/$version"
mkdir -p "$out"
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/"Developer ID Application: / && !found {print $2;found=1}')}"
[[ -n "$identity" && "$identity" != "-" ]] || { echo "No Developer ID Application identity" >&2; exit 1; }
dmgbuild="${DMGBUILD:-$PWD/build/dmgbuild/bin/dmgbuild}"
if [[ ! -x "$dmgbuild" ]]; then
    python3 -m venv build/dmgbuild
    build/dmgbuild/bin/pip install --disable-pip-version-check -r Installer/requirements.txt
fi
notarize() {
    local submission="$1"
    echo "Submitting ${submission##*/} to Apple"
    xcrun notarytool submit "$submission" --keychain-profile "$profile" --wait --output-format json > "$submission.json"
    [[ "$(plutil -extract status raw "$submission.json")" == Accepted ]] || { echo "See $submission.json" >&2; exit 1; }
}
app="$out/DachsClip.app"
dmg="$out/DachsClip-$version.dmg"
if [[ "${1:-}" != "--package-only" ]]; then
    bash test.sh
    ARCHS="arm64 x86_64" SIGN_IDENTITY="$identity" RELEASE=1 bash build.sh "$out"
    actual="$(xcrun lipo -archs "$app/Contents/MacOS/DachsClip")"
    [[ "$actual" == *arm64* && "$actual" == *x86_64* ]] || exit 1
    codesign -dv --verbose=4 "$app" 2>&1 | grep '^Authority=Developer ID Application:' >/dev/null
    ditto -c -k --keepParent "$app" "$out/submission.zip"
    notarize "$out/submission.zip"
    xcrun stapler staple -q "$app"
fi
xcrun stapler validate -q "$app"
codesign --verify --deep --strict "$app"
spctl --assess --type execute --verbose "$app"
xcrun swift Installer/Background.swift "$out/background.tiff"
"$dmgbuild" -s Installer/settings.py -D "app=$app" -D "background=$out/background.tiff" DachsClip "$dmg"
codesign --sign "$identity" --timestamp "$dmg"
notarize "$dmg"
xcrun stapler staple -q "$dmg"
xcrun stapler validate -q "$dmg"
spctl --assess --type open --context context:primary-signature --verbose "$dmg"
hdiutil verify "$dmg" >/dev/null
shasum -a 256 "$dmg"
