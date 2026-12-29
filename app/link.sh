compiler="${BLOOD:-$(command -v blood || true)}"
flags=()
case "${PLICO_CORE:-auto}" in
  swift) compiler="" ;;
  blood) [[ -x "$compiler" ]] || { echo 'Set BLOOD to a Blood 0.0.22 compiler.' >&2; exit 1; } ;;
  auto) ;;
  *) echo 'PLICO_CORE must be auto, swift or blood.' >&2; exit 64 ;;
esac
if [[ -n "$compiler" ]]; then
  (cd app/core && "$compiler" build plico --emit staticlib --target macos-arm64 --emit-header "$out/plico.h" -o "$out/libplico.a")
  flags=(-D BLOOD -import-objc-header "$out/plico.h" "$out/libplico.a")
else
  echo "Using Swift navigation"
fi
