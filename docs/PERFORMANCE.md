# Response and footprint

Local measurements on one Apple silicon Mac. The 15-tab sample used 120 synthetic navigation inputs. The median time through layout was 0.20 ms and p95 was 2.47 ms. With a 2x offscreen draw the median was 3.20 ms and p95 was 6.33 ms. In a later run the median under load was 0.39 ms through layout and 4.28 ms including the offscreen draw, with p95 of 3.14 ms and 8.77 ms respectively. No screen capture or keyboard permission was used.

A separate hidden Ardia run switched between two local pages. Each of 12 bursts previewed 13 navigation steps and committed once. The median was 80.81 ms to the page visibility event, 83.91 ms to its second animation frame and 125.00 ms to the acknowledgement. The final 12-burst run recorded 118.56 ms, 131.23 ms and 159.91 ms respectively. The harness checks compositor bitmaps outside the measurement. A direct CLI baseline in an earlier run reached a second frame in 36.13 ms. Plico also checks the current workspace and validates the result.

A Helium extension peer measured 19.74 ms median and 39.27 ms p95 to the second frame across 20 activations. That clock begins at the extension. These clocks have different starting points and exclude physical keyboard dispatch and display scanout.

| Idle sample                      | Physical footprint | CPU, one core | Interrupt wakeups/s |
| -------------------------------- | -----------------: | ------------: | ------------------: |
| Installed menu app, disconnected |          12.28 MiB |      0.00046% |                0.10 |
| Ardia inactive                   |          10.33 MiB |        0.008% |                0.27 |
| Ardia listening with CLI         |          23.11 MiB |        0.336% |               29.99 |
| Helium host                      |           8.63 MiB |        0.006% |                0.30 |

The installed menu app with native shortcuts was sampled for 10 seconds with both connections idle and no helper processes. The Ardia lab samples span 15 seconds. The listening total includes the signed CLI child, about 9.6 MiB. It stops on loss of foreground focus in browser mode. The 10-second Helium figure excludes the extension worker in the browser. These figures exclude the browser itself, Settings, visible panels and short-lived command peaks. Background load changes the results. The new input path has no modifier timer while disconnected. While paired, the timer runs at 10 Hz and increases to 125 Hz while Command or Control is down. The browser fixtures do not measure the foreground modifier timer. No physical key-to-display timing is claimed.
