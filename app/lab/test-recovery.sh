set -euo pipefail
cd "$(dirname "$0")/../.."
out="$PWD/build/Lab"
mkdir -p "$out"
xcrun swiftc -swift-version 5 -target arm64-apple-macosx26 -warnings-as-errors \
  -D PLICO_RECOVERY_TEST app/{Model,Recovery}.swift app/lab/test-recovery.swift \
  -o "$out/test-recovery"
"$out/test-recovery"
