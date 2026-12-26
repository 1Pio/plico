# Permissions and privacy

Plico is local software. No account, analytics service or remote Plico server is required. Browser searches and reopening URLs contact sites through the browser.

## Access

- Plico registers specific macOS hotkeys on focus changes. A registration is global while active. Plico checks the foreground process, the browser's reported focus and Secure Input before acting. It samples modifier state for hold and release. It does not install a keyboard event tap or require Accessibility, Input Monitoring or System & App Protection Override.
- Text entry is local to Plico's focused panel. The Helium search field reads the clipboard on Command-V. Command-Shift-C in Helium writes the current full address to the clipboard. Plico does not log keystrokes or clipboard contents.
- Ardia's official Command Line plugin supplies workspace state, change notifications and favicons. Plico verifies the signed browser and CLI, checks the running browser's lock and local socket, and sends supported operations through the CLI. Requests with page data use standard input. Plico does not grant itself browser or agent permissions.
- The Helium extension uses `tabs`, `tabGroups`, `nativeMessaging`, `storage`, `search` and `favicon`. It has no debugger, history, bookmarks, site permissions or content scripts. Incognito use is disabled. Plico accepts the extension's exact origin through the registered host and checks its signed browser parent, registration, bridge files and protocol. It rejects a second concurrent profile.
- Plico needs no microphone, screen recording, administrator privileges or Full Disk Access. Practice uses sample tabs with no browser access.

## Data lifetime

Normal-window tab IDs, titles, full URLs, group membership, order, icons and names can be processed locally. The active profile and window determine the allowed target. Plico stores preferences, group slot mappings and extension metadata locally. Ardia slot files use hashed scope names. Helium stores a profile ID and an ordered group fingerprint where unambiguous. Browser caches and passwords are outside the integration.

Recovery is in memory by default. Optional per-browser Keychain keys protect local AES-GCM archives bound to browser and profile. They include titles and full web addresses, which can contain sensitive query parameters. Unsupported destinations have title and address stripped from saved snapshots. If the key or archive is unavailable, settings indicate memory-only operation. Stopping saves keeps existing files. Forget removes the key and trashes the browser's encrypted snapshots. This does not remove independent backups.

Plico validates revisions, IDs and tab membership before submitting an operation and checks results. Browser changes can interrupt a multi-step operation. Inspect the refreshed layout before retrying. Private browsing, ambiguous windows and unsupported arrangements must never be used for qualification.

## Reporting

Use GitHub private vulnerability reporting if enabled or arrange a private report with the maintainer. Include the version, minimal reproduction and the violated boundary. Keep sensitive information, browser logs and real tab data out of public issues.
