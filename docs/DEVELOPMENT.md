# Development

Use macOS 26 on Apple silicon with the corresponding SDK, Python 3 and Node 22 or later. The shipping app has no JavaScript package dependency. The extension runs inside Helium.

```sh
npm ci --ignore-scripts
npm run format:check
PLICO_CORE=swift bash scripts/build.sh
```

The suite builds the lab and daily app sequentially. It exercises generated AppKit events, navigation, layout, recovery with synthetic keys, host registration, extension logic, install, update, interruption and rollback. The automated suite needs no Accessibility or Keychain approval. The daily bundle is at `build/Daily/Plico.app`. Use `bash scripts/build.sh --app-only` for a local build without tests.

The default build selects Blood when `BLOOD` is set to an absolute compiler path or `blood` is on PATH. With Blood 0.0.22 installed, run `PLICO_CORE=blood bash scripts/build.sh` to include the Blood unit tests and differential comparisons with the Swift engine and original C++ navigation model. The Swift path does not require that compiler. Set `PLICO_SIGNING_IDENTITY` only for a signing identity you control. The default is ad hoc. Use Swift Format for Swift, Ruff for Python and the pinned Prettier for JavaScript and docs.

## Browser qualification

Read the fixture before running it. Use only the official signed browsers and a Mac at normal memory pressure. The lab refuses redirected or unmarked directories. Never point the lab at an everyday profile. Ardia requires its official Command Line plugin. The bang test sends one public search. The conflict test intentionally closes other tabs in a disposable window.

```sh
bin=build/Lab/Plico.app/Contents/MacOS/Plico
python3 app/lab/ardia.py bang
python3 app/lab/ardia.py conflict
python3 app/lab/ardia.py launch
"$bin" --check-panel
bash app/lab/test-ardia.sh
python3 app/lab/ardia.py baseline
python3 app/lab/ardia.py rapid
python3 app/lab/idle.py
python3 app/lab/ardia.py quit
python3 app/lab/helium.py --test
python3 app/lab/helium.py --smoke
python3 app/lab/helium.py --idle
```

For manual panel input run `python3 app/lab/ardia.py board` with the hidden lab stopped. This opens a disposable window and a keyable panel. Verify that Command-Shift-4 moves the selected sample tab into stack 4 in Practice. Press Escape to dismiss the screenshot cursor if the system takes priority. Test Shift-4 and check that registrations are released on focus loss. Keep focus stable and use only disposable tabs. Verify keyboard interception on harmless navigation first. Do not send native Command-Shift-K to a personal window.

## Release checks

Check the versions in the app plist, extension manifest and package metadata. Verify a clean build with Apple tools alone. Inspect public diffs and history for personal data and generated files. Run browser tests separately from CI. Verify the exact installed signature, registration, reconnect, shortcut registration and release, window matching, encrypted saves after restart and physical keyboard behavior. Keep a verified rollback copy. Record the limits in [qualification](QUALIFICATION.md). A public source PR does not distribute or notarize an app.
