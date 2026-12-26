set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/build/Lab"
mode=()
case "${1:-lab}" in
  lab) ;;
  daily) out="$PWD/build/Daily"; mode=(-D DAILY) ;;
  *) echo "Usage: bash app/build.sh [lab|daily]" >&2; exit 64 ;;
esac
app="$out/Plico.app"
export MACOSX_DEPLOYMENT_TARGET=26.0
export SDKROOT="$(xcrun --show-sdk-path)"
[[ "$(uname -m)" = arm64 && "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ]] || { echo 'Plico requires macOS 26 or later on Apple silicon.' >&2; exit 1; }
mkdir -p "$out"
stage="$(mktemp -d "$out/stage.XXXXXX")"
candidate="$stage/Plico.app"
mkdir -p "$candidate/Contents/MacOS" "$candidate/Contents/Resources"
source app/link.sh
xcrun swiftc -swift-version 5 -warnings-as-errors -target arm64-apple-macosx26 -O -whole-module-optimization ${mode[@]+"${mode[@]}"} ${flags[@]+"${flags[@]}"} app/*.swift -o "$candidate/Contents/MacOS/Plico"
cp app/Info.plist "$candidate/Contents/"
if [[ "${1:-lab}" = daily ]]; then
    plutil -replace CFBundleIdentifier -string cc.helwig.plico "$candidate/Contents/Info.plist"
    mkdir -p "$candidate/Contents/Resources/Helium" "$stage/Plico.iconset"
    xcrun swift app/tools/icon.swift "$stage/Plico.iconset"
    iconutil -c icns -o "$candidate/Contents/Resources/Plico.icns" "$stage/Plico.iconset"
    plutil -insert CFBundleIconFile -string Plico "$candidate/Contents/Info.plist"
    cp app/helium/{manifest.json,bridge.mjs,model.mjs} "$candidate/Contents/Resources/Helium/"
    cp LICENSE "$candidate/Contents/Resources/LICENSE"
fi
identity="${PLICO_SIGNING_IDENTITY:--}"
if [[ "$identity" = "-" ]]; then
    codesign --force --sign - "$candidate"
else
    stamp=--timestamp=none
    if [[ "$identity" = "Developer ID Application:"* ]]; then stamp=--timestamp; fi
    codesign --force --options runtime "$stamp" --sign "$identity" "$candidate"
fi
codesign --verify --strict "$candidate"
if [[ -e "$app" ]]; then
    mv "$app" "$stage/previous.app"
fi
if ! mv "$candidate" "$app"; then
    if [[ -d "$stage/previous.app" ]]; then mv "$stage/previous.app" "$app"; fi
    exit 1
fi
echo "$app"
