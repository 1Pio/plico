# Plico

Plico is a keyboard tab switcher for Ardia and Helium on Apple silicon Macs running macOS 26 or later.

Hold Command and press H or L to move along a strip of loose tabs and numbered stacks. J and K move inside the selected stack. A dot marks the page still on screen. Release Command to switch once, or press Escape to stay put. Add Shift to move a tab. Press W while holding Command to close the highlighted tab and keep navigating. Release immediately after a close to stay on the displayed page. The Liquid Glass strip shows where each tab lives and disappears when you finish.

## Try it

Build from a reviewed checkout with Apple Command Line Tools. No browser permissions are needed to try the sample workspace.

```sh
bash scripts/build.sh --app-only
open build/Daily/Plico.app
```

Choose **Practice**. Press 2, J and Return to visit the second tab in stack 2. Try Shift with a number to sort a tab. Escape cancels a change or exits Practice.

## Install

Run `bash Install.command` from the checkout. If you already use Plico Helium Companion, read the [migration and rollback instructions](docs/INSTALLATION.md) first. This source build is locally signed and has no Apple notarization.

1. Open Plico from your Applications folder and choose **Browsers**. Shortcuts require no macOS privacy grant.
2. In Ardia, enable the official Command Line plugin and choose **Connect** in Plico. Ardia keeps its own Command-T, default search engine and bangs.
3. For Helium, choose **Set up** and load the supplied extension in one profile. Migrated users reload the existing extension once.
4. Optional. In **Recovery**, enable encrypted local storage for each browser you want to protect across restarts. Otherwise layouts stay in memory.

**In Ardia use Command-Shift-Up to move up.** Ardia can close the other tabs with Command-Shift-K whenever Plico cannot intercept it. Never use that shortcut to test whether Plico is connected.

[Keyboard guide](docs/USAGE.md) · [Permissions and privacy](SECURITY.md) · [Test evidence and limits](docs/QUALIFICATION.md) · [Performance](docs/PERFORMANCE.md) · [Development](docs/DEVELOPMENT.md)

Plico is licensed under [GPL-3.0-only](LICENSE).
