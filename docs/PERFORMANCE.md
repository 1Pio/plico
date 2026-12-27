# Response and footprint

On one Apple silicon Mac, three runs of 120 synthetic inputs in a 15-tab sample took 0.089 to 0.106 ms median through selection and panel layout (p95 1.09 to 5.04 ms). Including a 2x offscreen draw of the foreground, medians were 0.71 to 1.00 ms (p95 2.90 to 7.42 ms). This measures the app's work and excludes window compositing, Liquid Glass rendering and the display.

Holding Command alone reveals the strip after 150 ms. A shortcut bypasses that delay. The strip opens with a 105 ms scale transition. Selection and row movement use 85 to 95 ms transitions. A new step within 50 ms cancels motion. Reduce Motion skips it. Releasing Command dismisses the strip immediately.

A separate hidden Ardia run switched between two local pages. Each of 12 bursts previewed 13 navigation steps and committed once. The median was 80.81 ms to the page visibility event, 83.91 ms to its second animation frame and 125.00 ms to the acknowledgement. The final 12-burst run recorded 118.56 ms, 131.23 ms and 159.91 ms respectively. The harness checks compositor bitmaps outside the measurement. A direct CLI baseline in an earlier run reached a second frame in 36.13 ms. Plico also checks the current workspace and validates the result.

A Helium extension peer measured 19.74 ms median and 39.27 ms p95 to the second frame across 20 activations. That clock begins at the extension. These clocks have different starting points and exclude physical keyboard dispatch and display scanout.

| Idle sample                      | Physical footprint | CPU, one core | Interrupt wakeups/s |
| -------------------------------- | -----------------: | ------------: | ------------------: |
| Installed menu app, disconnected |          12.28 MiB |      0.00046% |                0.10 |
| Ardia inactive                   |          10.33 MiB |        0.008% |                0.27 |
| Ardia listening with CLI         |          23.11 MiB |        0.336% |               29.99 |
| Helium host                      |           8.63 MiB |        0.006% |                0.30 |

The installed menu app with native shortcuts was sampled for 10 seconds with both connections idle and no helper processes. The Ardia lab samples span 15 seconds. The listening total includes the signed CLI child, about 9.6 MiB. It stops on loss of foreground focus in browser mode. The 10-second Helium figure excludes the extension worker in the browser. These figures exclude the browser itself, Settings, visible panels and short-lived command peaks. Background load changes the results. The new input path has no modifier timer while disconnected. While paired, the timer runs at 10 Hz and increases to 125 Hz while Command or Control is down. The browser fixtures do not measure the foreground modifier timer. No physical key-to-display timing is claimed.
