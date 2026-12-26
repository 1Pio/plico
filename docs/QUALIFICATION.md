# Qualification

These results cover the 0.5.0 source candidate on Apple silicon with a macOS 26 deployment target. The browser fixtures used separate data directories, sample pages and disposable groups. They never targeted a personal window.

## Verified

- The Swift path builds without a Blood compiler. Blood 0.0.22 passed six unit tests. The Blood and original C++ models matched on 32,768 selection and ordering steps. Another 32,768 steps compared Swift and Blood selection, lane order and remembered tabs, including sparse and overflow stacks.
- On macOS 27.3.1, native exclusive registration of Command-Shift-4 succeeded without a privacy grant. A process-local Carbon press and release routed the tab to stack 4. Unregistration and stale event rejection passed. Practice accepted generated Command-Shift-4 and Shift-4 events and cancelled the change with Escape. These checks do not exercise physical keyboard routing through the system screenshot service.
- AppKit handled generated key events in Practice across repeated selections. Session checks covered rapid inputs during a pending activation, Escape, focus loss, cancellation on panel dismissal or navigation, Shift movement, numbers, Control-Tab and native Ardia Command-T and Option-L pass-through. The offscreen strip test checks the selection baseline, bottom edge, overflow and constrained layouts.
- Ardia 0.2.53 with Brave selected opened YouTube results for `!yt IANA example domains` from native Command-T. The test checked the destination and search field. Three consecutive final runs passed. Title-only changes retain the target revision. The signed CLI reported live changes, switched tabs, moved tabs across and within groups, rejected stale requests and resumed its event stream. Recovery reopened a closed group and a missing middle tab with matching membership, labels, colors and order.
- Native Ardia Command-Shift-K reduced five disposable tabs in two groups to one tab in one group. Plico consumed the synthetic chord in the session test and moved the tab on release. This does not prove macOS delivered the chord to Plico before Ardia. Prefer Command-Shift-Up.
- Helium's public scripting interface lacked the group information and change stream used here. A real extension worker and isolated test peer exercised switching, moving, stale refusal, sparse slots, favicons and recovery. A separate browser run used the compiled native host and produced a checkpoint. Eight JavaScript tests passed, including a check on the extension permission set.
- Tests covered encrypted persistence with synthetic keys, tampered archives, retention, restart matching, unsafe URLs and ambiguity. Registration tests covered modification, symlinks, updates and exclusive locking. Installer tests covered fresh installation, update, foreign target refusal, interruption and rollback. Local installation verified the signed app, official Ardia endpoint and signatures, matching Helium files and retirement of the old host.

## Remaining acceptance

The installed app still needs browser connection checks with real input. Physical keyboard latency and shortcuts, screen-composited Liquid Glass, user Keychain consent, login launch, physical multi-display behavior and a full crash-and-relaunch cycle are unverified. A group-only rename can wait for the next refresh. Protected pins, nested stacks, split layouts and ambiguous identities can prevent movement or recovery. No general recovery guarantee applies to entire lost windows or profiles.

See [performance](PERFORMANCE.md) for measured scope. The project provides source builds. It has no notarized installer.
