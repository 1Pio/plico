set -euo pipefail
cd "$(dirname "$0")/../.."
out="$PWD/build/Lab/Parity"
compiler="${BLOOD:-blood}"
export MACOSX_DEPLOYMENT_TARGET=26.0
export SDKROOT="$(xcrun --show-sdk-path)"
mkdir -p "$out"
(
  cd app/core
  "$compiler" test
  "$compiler" build plico --emit staticlib --target macos-arm64 --emit-header "$out/plico.h" -o "$out/libplico.a"
)
xcrun clang++ -std=c++20 -O2 -I. -I"$out" app/lab/test-core.cc plico/core/navigator_model.cc "$out/libplico.a" -o "$out/parity"
"$out/parity"
xcrun swiftc -swift-version 5 -D BLOOD -D COMPARE -import-objc-header "$out/plico.h" \
  app/Engine.swift app/lab/test-engine.swift "$out/libplico.a" -o "$out/check-engine"
"$out/check-engine"
