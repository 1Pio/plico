#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-}" in
  --app-only) exec bash app/build.sh daily ;;
  "") ;;
  *) echo 'Usage: bash scripts/build.sh [--app-only]' >&2; exit 64 ;;
esac

bash app/build.sh lab
lab="$PWD/build/Lab"
app="$lab/Plico.app/Contents/MacOS/Plico"
"$app" --test
"$app" --check-demo
bash app/lab/test-recovery.sh
xcrun swiftc -swift-version 5 -target arm64-apple-macosx26 -warnings-as-errors \
  app/HeliumRegistration.swift app/lab/test-helium-registration.swift -o "$lab/check-host"
"$lab/check-host"
if [[ "${PLICO_CORE:-auto}" != swift && -n "${BLOOD:-$(command -v blood || true)}" ]]; then
  bash app/lab/test-core.sh
fi
node --test app/lab/*.test.mjs
bash app/build.sh daily
daily="$PWD/build/Daily/Plico.app"
"$daily/Contents/MacOS/Plico" --check-settings
"$daily/Contents/MacOS/Plico" --check-demo
codesign --verify --strict --deep "$daily"
imports="$(xcrun nm -u "$daily/Contents/MacOS/Plico")"
if grep -Eq '_(AXIsProcessTrusted|AXUIElementCreateApplication|CGEventTapCreate|CGRequest(Listen|Post)EventAccess)' <<< "$imports"; then
  echo 'Unexpected privileged keyboard API in Plico.' >&2
  exit 1
fi
echo 'PASS keyboard permission boundary'
xcrun swift app/tools/install.swift --test
python3 app/tools/migrate.py --test
