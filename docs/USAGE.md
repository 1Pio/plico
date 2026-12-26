# Using Plico

Hold Command briefly to look around, or use a shortcut immediately. Loose tabs appear as individual icons. Numbered clusters represent stacks. The selected stack opens vertically around the highlighted tab. A dot marks the current browser page and an outline marks a moved tab. The position indicator shows a tab's index or its stack name and position. Disable the indicator in Browsers if you prefer.

| Shortcut                              | Action                                                                |
| ------------------------------------- | --------------------------------------------------------------------- |
| Command-H / L or Command-Left / Right | Preview the previous or next loose tab or stack                       |
| Command-J / K or Command-Down / Up    | Move down or up within a stack, wrapping at the ends                  |
| Command-1 through 9                   | Visit the remembered tab in that stack                                |
| Add Shift to a direction              | Move the selected tab                                                 |
| Command-Shift-1 through 9             | Sort into a stack and select the next source tab                      |
| Control-Tab / Control-Shift-Tab       | Cycle recent tabs, releasing Control to switch                        |
| Command-B                             | Leave the strip open for arrows, clicks or scrolling                  |
| Return / Escape                       | Commit / cancel                                                       |
| Command-W while the navigator is open | Close the highlighted tab                                             |
| Command-M                             | Toggle mute                                                           |
| Command-Option-R                      | Preview an earlier layout, choose with arrows and restore with Return |

In Practice or after Command-B, use H, J, K, L, arrows and numbers without Command. Shift-4 sends the selected tab to stack 4. Return applies the change and Escape cancels it. This also works when macOS or another app handles Command-Shift-4. Plico leaves system screenshot settings alone.

**Use Command-Shift-Up in Ardia.** Native Command-Shift-K can close all other tabs when Plico is unavailable. In an unpaired or protected window, browser shortcuts may take effect. Plico never changes the browser's shortcut settings.

In Ardia, Command-T opens the browser's own search. With Brave selected, try `!yt IANA example domains`. In Helium, Command-T searches open tab titles, hosts and stacks or opens an address, a YouTube bang or a search through Helium's selected engine. Use arrows to choose an existing tab. Command-semicolon edits the current address. Command-Shift-C copies the full address. The old history and bookmark search, debugger indicators, custom bindings and opener-aware Backspace are not included.

## Recovery

Plico retains up to eight earlier layouts when tabs disappear. Recovery can reopen up to 100 missing unpinned HTTP(S) pages in the matching normal window. Tab membership, group labels, colors and order are checked. A snapshot can be withheld if recovery would reorder surviving tabs, duplicate a destination, cross profiles or change a protected tab. The browser can partially apply operations. Recheck the result before retrying.

A restart requires previously enabled encrypted storage and a surviving matching window. Helium can reconcile a single unambiguous window across sessions. Ardia requires the same window ID. Plico cannot recover page contents, forms, login state, private windows, an entire lost profile or arbitrary nested and split layouts.
