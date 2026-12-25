#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
build="${1:-$PWD/build}"
mkdir -p "$build"
build="$(cd "$build" && pwd)"
out="$build/DachsClip.app"
scratch="$(mktemp -d "$build/build.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
app="$scratch/DachsClip.app"
icons="$scratch/DachsClip.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
cp Info.plist "$app/Contents/Info.plist"
xcrun swift Scripts/MakeIcon.swift Assets/DachsClip.png "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/DachsClip.icns"
binaries=()
jobs=()
for arch in ${ARCHS:-$(uname -m)}; do
  case "$arch" in arm64|x86_64) ;; *) echo "Unsupported architecture: $arch" >&2; exit 1;; esac
  xcrun swiftc -parse-as-library -swift-version 5 -target "$arch-apple-macos14.0" -O -whole-module-optimization Sources/*.swift -o "$scratch/$arch" & jobs+=($!)
  binaries+=("$scratch/$arch")
done
for job in "${jobs[@]}"; do wait "$job"; done
xcrun lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/DachsClip"
# macOS ties the keychain item and the paste permission to the signature. An ad-hoc one changes with every build,
# so use a real identity when there is one. SIGN_IDENTITY=- forces ad-hoc.
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/"Developer ID Application: / && !found {print $2;found=1}')}"
if [[ -n "$identity" && "$identity" != "-" ]]; then
  stamp="--timestamp=none"
  [[ -n "${RELEASE:-}" ]] && stamp="--timestamp"
  codesign --force --options runtime --sign "$identity" "$stamp" "$app"
else
  codesign --force --sign - --timestamp=none "$app"
fi
codesign --verify --strict "$app"
if [[ -e "$out" ]]; then
  if [[ "$(plutil -extract CFBundleIdentifier raw "$out/Contents/Info.plist")" != "com.bananapanya.dachsclip" ]]; then
    echo "Destination contains a different app" >&2; exit 1
  fi
  mv "$out" "$scratch/prior.app"
fi
mv "$app" "$out"
echo "$out"
