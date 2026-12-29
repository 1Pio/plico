# Architecture

Plico is a menu bar app with two browser-specific connections. `app/main.swift` selects the daily controller, Practice or a lab process. `app/Daily.swift` owns browser activation, connection checks, storage choices and teardown. The installer uses a separately signed daily bundle. Test fixtures live in marked directories and never register a test host in a normal profile.

## Navigation

When the browser is frontmost, `Input.swift` registers the current mode's shortcuts with `RegisterEventHotKey`. The OS treats these as global registrations. Plico unregisters them on deactivation, checks the foreground PID and browser snapshot again on delivery, and ignores retired registration IDs. While Ardia is connecting it reserves Command-Shift-K to guard against the browser's close-other-tabs command. Secure Input suspends handling. Browser operations independently check their target window and revision. There is no Accessibility inspection of individual dialogs.

Plico samples modifier flags every 100 ms while a browser is paired and every 8 ms while Command or Control is down. A registered chord starts navigation immediately. The strip can become key without activating the menu app for latched navigation, editing, search and recovery. Text events stay in that window. Practice registers Command-Shift-number only while its window is key and the app is active.

`Session.swift` owns the gesture state and holds a single request in flight. It queues up to 64 simple navigation inputs during an activation and requires a matching acknowledgement and target before continuing. A close removes the highlighted tab from the preview immediately. Each distinct W press targets a specific tab ID. Only the expected removal in the same window and profile can advance the queue. Browser events may arrive before the reply. Focus loss, an unexpected layout or a failed close cancels remaining work. Only confirmed snapshots enter recovery history. `Draft.swift` maps tab identities to dense integers, holds the proposed ordering separately and materializes native lanes on moves. `Engine.swift` selects the Blood core in `app/core` or the equivalent Swift path at build time. The historical C++ model remains only as a differential test reference.

`Glass.swift` puts the strip, stack and recovery controls inside AppKit `NSGlassEffectView` instances. An `NSGlassEffectContainerView` joins the strip and stack. The selection stays on the horizontal strip while rows move vertically. Layout and hit testing use the same tab identities and bounds. Core Animation handles the reveal and short transitions. Rapid input cancels them and Reduce Motion skips them. When navigation ends, the session clears the panel. Site icons come from the browser and have a bounded in-memory cache. Missing sites get initials. Practice uses local SF Symbols.

## Browser boundary

Ardia uses the official signed CLI. A listener coalesces notifications, and the controller stops it when Ardia loses foreground focus. A commit checks the live workspace, computes bounded supported operations and validates the response. Normal windows, profiles, group metadata, current tab and protected layouts receive separate checks. The CLI installation and the browser data directory have different locations. `--diagnose` verifies the endpoint and code signatures without listing the user's tabs.

Helium runs the packaged Manifest V3 worker. Native messaging launches another instance of the signed app with the exact extension origin. The native host has no menu, connects only to the signed browser and holds an exclusive lock on the registration. Removing the registration ends the host. A separately launched menu app can quit without ending the browser-owned host. The worker reads normal tabs and groups, coalesces events, checks each plan, applies operations and returns authoritative snapshots.

## Recovery

`Recovery.swift` keeps the latest layouts and pre-loss snapshots, coalescing bursts of closes. Memory-only mode is the default. Optional encrypted archives use a per-browser Keychain key and bind the browser and profile to the archive. The lab uses a separate plaintext fixture format. Recovery reconciles existing tabs, refuses ambiguous matches, preserves surviving order and limits missing destinations. Browser commands can partially succeed. Always read back the resulting layout.
