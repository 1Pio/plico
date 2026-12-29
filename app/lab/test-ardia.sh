set -euo pipefail
cd "$(dirname "$0")/../.."
out="$PWD/build/Lab"
mkdir -p "$out"
source app/link.sh
xcrun swiftc -swift-version 5 -target arm64-apple-macosx26 ${flags[@]+"${flags[@]}"} app/{Engine,Model,Recovery,Ardia,Draft,Session,Glass,Input}.swift app/lab/test-ardia.swift -o "$out/test-ardia"
"$out/test-ardia"
