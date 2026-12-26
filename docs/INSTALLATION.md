# Install, update and remove Plico

Plico requires an Apple silicon Mac, macOS 26 or later, and Apple Command Line Tools with the macOS 26 SDK. Install the tools with `xcode-select --install` if necessary. The default source build works without Blood or Node. Run the commands below from the checkout root.

## First installation

Run `bash Install.command`. The installer builds and checks a candidate, copies it to a private staging folder, verifies its signature and moves it into `~/Applications/Plico.app`. It refuses a running Plico process or an unrecognized bundle. The menu bar icon looks like a stack. Click it for Settings, Practice or connection status.

Plico needs user approval in System Settings → Privacy & Security → Accessibility for browser shortcuts. Click **Allow** in Plico, enable the installed copy and return to Settings. Use **Recheck**. If the app is absent, add it with the plus button. Quit and reopen it if necessary. An ad hoc rebuild may require removing and re-adding the entry. A local identity you control can be supplied through `PLICO_SIGNING_IDENTITY`. No certificate or private key is included.

- **Ardia** uses its standard data directory and the official Command Line plugin in Ardia Settings → Plugins. Connect in Plico and bring a normal browser window forward. No Helium extension, agent configuration or remote debugging port is involved.
- **Helium** uses the official signed browser in its normal profile location. Start Helium once. Choose **Set up** in Plico and open `helium://extensions`. Enable Developer mode, choose **Load unpacked** and select the folder revealed by Plico. Only one profile may own the connection. Click the extension to reconnect after permission changes.
- **Recovery** starts in memory. Enable local storage per browser for restart recovery. For Helium, disconnect before changing storage, then set up again and click the extension. Respond to any Keychain prompt yourself.
- **Open at login** is optional. Check Login Items if macOS asks for approval.

## Move from the previous companion

Run `bash Install.command --replace`. This verifies the installed receipt, application signature, extension hash, origin and native registration. It withdraws the old host, stops only the matching companion child of Helium, and keeps the former app, registration, extension and receipt in a UUID folder under `~/Library/Application Support/Plico/Rollback/`. The new extension retains its public ID and unpacked folder. Reload Plico in `helium://extensions` once. Browser windows and profile databases are left in place. The old Accessibility entry does not grant access to the new bundle.

If the process is interrupted, use the UUID printed before the handoff. Quit Plico, disable its Helium extension without removing the registration, then run `python3 app/tools/migrate.py --rollback UUID`. This restores the original files after checking the recorded hashes. Reload the extension and enable it. If files have since changed, preserve both versions and inspect the mismatch before retrying.

## Update or roll back the app

Disconnect Helium and quit Plico, including Practice, before rerunning the installer. Plico retains a previous signed app on update. To return to it, run `xcrun swift app/tools/install.swift --rollback UUID` with the UUID from the update. Reconnect in Settings to refresh the unpacked extension and reload it in Helium if its files changed. A fresh install does not create a previous version.

## Troubleshoot or uninstall

Run `~/Applications/Plico.app/Contents/MacOS/Plico --diagnose` for permission status, Ardia endpoint and signature checks, Helium registration and bridge state. A registered host can still be waiting for its extension. The signed browser and tab set must match the focused normal window. Recheck after closing a dialog or moving overlapping windows. Secure Input can suspend shortcuts. Avoid destructive shortcuts when disconnected.

To remove Plico, turn off Open at login. Disconnect Helium, remove the extension from Helium, and use **Forget saved layouts** for each browser if desired. Quit Plico and revoke Accessibility. Move the app to Trash. Review the rollback copies before trashing `~/Library/Application Support/Plico/` and the unpacked extension folder. Never remove the browser's data directory.
