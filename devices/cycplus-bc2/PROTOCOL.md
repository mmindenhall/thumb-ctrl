# CYCPLUS BC2 Bluetooth button notifications

This is an observational specification for receiving button events, not a manufacturer specification. The evidence is a set of Bluetility captures on macOS from one `CYCPLUS BC2 19657` on 2026-12-29. [Device Information](device-info.txt) reports hardware `1.0`, firmware `15.3.0`, software `1.2.0`. Other revisions have not been tested. The field interpretations below are based on the captures; BikeControl source was consulted earlier in the investigation.

**Reset warning:** The instructions identify holding both buttons for five seconds as a reset. Use brief taps only when testing combinations.

## Receiving events

Connect as a Bluetooth LE central. Discover the Nordic UART Service and subscribe to its TX notifications. No trainer, vendor app, unlock step or application-level write was needed on this unit. The device name above is an example, not a required identifier.

| Attribute | UUID | Observed operation |
| --- | --- | --- |
| Service | `6E400001-B5A3-F393-E0A9-E50E24DCCA9E` | Discover characteristics |
| RX, host to BC2 | `6E400002-B5A3-F393-E0A9-E50E24DCCA9E` | Write offered; not tested |
| TX, BC2 to host | `6E400003-B5A3-F393-E0A9-E50E24DCCA9E` | Subscribe to notifications |

The unit also exposed Battery, Device Information and `FE59`. None was required to receive presses. No periodic traffic was observed during a short idle sample. Do not rely on an initial state report when subscribing.

## Packet layout

All 358 notifications in the linked button logs are 14 bytes. Offsets are zero-based; byte values are hexadecimal. Example: [first repeated press](01-repeated-presses.txt#L1).

```text
Offset (decimal)  00 01 02 03 04 05 06 07 08 09 10 11 12 13
Value (hex)       FE EF FF EE 02 06 01 03 03 02 5D 00 00 6C
```

| Offset | Observed interpretation |
| --- | --- |
| 0–5 | Constant `FE EF FF EE 02 06`; meaning of individual fields unknown |
| 6, 7 | Most recent state of + and −, respectively |
| 8, 9 | Independent event counters for + and −, respectively |
| 10 | Apparent battery percentage (`5D` = 93% in the example) |
| 11 | Always `00`; purpose unknown |
| 12–13 | Apparent additive checksum, high byte first |

In every saved packet, `256 × byte[12] + byte[13]` equals the sum of bytes 5 through 10 inclusive. In the example, `6 + 1 + 3 + 3 + 2 + 93 = 108` (`006C`). The [rollover log](09-counter-rollover.txt#L112) includes sums above 255. This is a matching formula, not proof of the exact checksum boundaries: the prefix never changed and byte 11 was always zero.

## Interpreting button state

Each notification contains both buttons, even when only one changed. Compare counters separately within a connection; an unchanged button's previous state is not another action. A counter advances on each observed transition, including recognition of a hold. It does not count complete clicks.

| State | Observation |
| --- | --- |
| `00` | Seen on the untouched button in the initial session screenshot; tentatively uninitialized |
| `01` | Pressed |
| `02` | Released after a very quick tap |
| `03` | Released after an ordinary short press |
| `04` | Hold recognized by the device; button still down, not another press |
| `05` | Released after a recognized hold |

Treat `02`, `03` and `05` as releases. The logs do not establish the duration thresholds. A five-second test hold does **not** establish a five-second recognition threshold. Thumb Ctrl's [gesture timing](../../REQUIREMENTS.md#gesture-timing) is separate from these hardware states.

## Capture evidence

Filenames identify experiments, not a continuous stream. The text exports do not timestamp individual notifications.

| Capture | Notifications | Result |
| --- | ---: | --- |
| [01 — repeated presses](01-repeated-presses.txt) | 20 | Five + taps, then five − taps. Each produced `01 → 03`. Only the active counter advanced. |
| [02 — long presses](02-long-presses.txt) | 6 | Each five-second hold produced `01 → 04 → 05`, with no periodic repeats. |
| [03 — double-clicks](03-double-clicks.txt) | 8 | Two presses per button, each with its own release. No separate double-click event observed. |
| [04 — quick taps](04-quick-taps.txt) | 20 | All ten isolated taps produced `01 → 02`. `02` is not unique to double-clicks. |
| [05 — simultaneous presses](05-simultaneous-presses.txt) | 20 | Five brief overlaps. Each produced + down, − down, − up, + up. Both states were `01` during overlap. Don't assume a fixed ordering. |
| [06 — post-reset](06-post-reset.txt) | 4 | First observed counters were `09` and `02`, lower than before the reset. Intervening activity was not saved; starting values are unknown. |
| [09 — counter rollover](09-counter-rollover.txt) | 280 | 140 + taps, 79 quick and 61 ordinary releases. + advanced `FF → 00` at lines 231–232, with no gaps. − stayed at `10`. Rollover on − has not been tested. |

Additional observations from Bluetility screenshots, not separate text exports:

- **Battery:** Byte 10 was `5C` on press and release, and an immediate standard Battery Level read returned `5C` (92%). An earlier read returned `5B`. Use the standard characteristic if a reading is needed before the first press.
- **Reconnect:** Before a brief Bluetooth disconnect the counters were `16/0E` (+/−). After resubscribing, one tap per button yielded `17/0E`, `18/0E`, `18/0F`, `18/10`. Counters persisted in this trial. A Bluetooth disconnect is not a device reset.

## Sleep and open questions

The supplied instructions say that after 30 minutes of inactivity the BC2 sleeps, and that pressing any button wakes it and reconnects it to a remembered **trainer**. This does not establish automatic reconnection to a generic BLE app. Test whether the wake press reaches the app, how quickly notifications resume, and whether counters survive sleep. No simultaneous connections to multiple hosts were tested.
