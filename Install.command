#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
[[ "$(uname -s)" = Darwin ]] || { echo 'Plico requires macOS.'; exit 1; }
xcode-select -p >/dev/null 2>&1 || { echo 'Install Apple Command Line Tools with xcode-select --install'; exit 1; }
echo 'Building Plico locally. This source build is not notarized.'
if [[ -z "${PLICO_SIGNING_IDENTITY:-}" ]]; then
  echo 'Ad hoc builds may need Accessibility access removed and re-added after an update.'
fi
legacy="$HOME/Library/Application Support/Plico Helium Companion/installation.json"
if [[ -e "$legacy" && "${1:-}" != --replace ]]; then
  echo 'A previous companion is installed. To migrate it with a verified rollback copy run bash Install.command --replace'
  exit 1
fi
bash scripts/build.sh --app-only
xcrun swift app/tools/install.swift
if [[ -e "$legacy" ]]; then python3 app/tools/migrate.py --replace; fi
open "$HOME/Applications/Plico.app"
