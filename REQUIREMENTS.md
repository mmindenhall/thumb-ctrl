# Thumb Ctrl requirements

Thumb Ctrl maps physical Bluetooth controller buttons to configurable keyboard or system actions. The first controller is the [CYCPLUS BC2](devices/cycplus-bc2/PROTOCOL.md). No trainer, account, subscription or cloud service should be required. The project is intended for public release under the [MIT license](LICENSE). Use original implementations based on device observations or suitably licensed specifications; do not copy BikeControl code.

## Primary use case

Control **YouTube TV on a Chromebook** while rowing, with the installed web app in front and Thumb Ctrl in the background. Use a standalone Chrome extension for web playback, including 15-second seeks, and Android navigation for Play Store players.

The key precision test is skipping an NFL commercial break: **nine rapid + taps must dispatch exactly nine right-arrow actions**, without waiting for a possible double-click. That is 2 minutes 15 seconds if the player accepts each skip. Count dispatches separately from actual playback changes.

## Platform scope

Flutter is the preferred UI framework, not a final dependency decision. Share gesture handling across controllers and platforms. Present only actions the selected output method supports. The following are planned capabilities, not hardware test results.

| Target | Intended output and distribution |
| --- | --- |
| Chrome | Unpacked Manifest V3 extension. Connect directly to the BC2 without an open tab, explain the required Bluetooth flag, and control video or audio in any focused tab or web app. Offer simulated keyboard shortcuts for sites that accept them, and explain their limits. |
| Android, including ChromeOS Android runtime | Downloadable APK. A user-enabled accessibility service sends supported system actions to the foreground Android app. Prioritize D-pad left and right; also consider up, down, select, back, home and recents. Media controls are separate. Do not promise arbitrary keyboard injection. |
| macOS | Downloadable app. Configurable keyboard keys and modifier combinations to the focused app via `CGEvent`, with Accessibility permission. |
| Windows | Downloadable app. Configurable keyboard keys and modifier combinations via `SendInput`, subject to Windows privilege restrictions. |

On ChromeOS, verify actual playback in each player. Android [D-pad accessibility actions](https://developer.android.com/reference/android/accessibilityservice/AccessibilityService#GLOBAL_ACTION_DPAD_LEFT) target Android applications only. Both applications need a persistent option to release the BC2 to the other.

### Desktop media controls

On macOS and Windows, offer Previous track, Play/Pause, Next track, Mute, Volume Down and Volume Up independently of keyboard shortcuts. Allow assignment to any gesture. Default repeat to off and allow it only for volume adjustments among these controls. Test mode must not affect playback or volume.

### Android media controls

Offer six independently assignable actions on Android and ChromeOS. Media-only mappings must not require enabling the accessibility service.

- **Play/Pause, Stop, Previous, Next:** Send a media key press and release via [Android AudioManager](https://developer.android.com/reference/android/media/AudioManager). Android routes playback commands to a media session, not necessarily the foreground app. A player may ignore unsupported commands. Previous and Next are not substitutes for 15-second seeks.
- **Volume Up, Volume Down:** Adjust media volume by one system step per action, not ringer volume. Respect device volume limits.

Default repeat to off for media mappings. Allow users to enable repeat for volume adjustments. Test mode must preview actions without affecting playback or system volume.

## Controller assignments

Support one BC2 or two connected to the same host at once, for example one under each thumb on a rowing handle or handlebars. A second controller is optional. Concurrent hardware operation has not yet been verified.

- Let the user identify each controller by pressing a button without firing its mapping, and give it a label such as Left or Right. Remember assignments by device identity, not model name, discovery order or connection order.
- Map each controller's + and − independently. For example, map the left controller to rewind and forward and the right to volume down and up. Show the controller label alongside each event in Test mode.
- Track counters, holds, repeats, double-clicks and combinations separately per controller. Identical packets from different controllers are separate inputs. A + on one and a − on the other must not trigger a two-button combination.

## Manual profiles

- One named profile is active for all controllers. Each profile stores the two button mappings and combination per controller. Controller identities and labels, timing, feedback and appearance stay global.
- Preserve existing assignments in Default. Allow creation from defaults, duplication, renaming and confirmed deletion. Keep at least one profile. Remember the active selection across restarts.
- Switching requires no Bluetooth reconnect. Cancel pending actions on both controllers and ignore held buttons until a fresh press. Forgetting a controller removes it from all profiles.

- Transfer the active profile as a `.thumbctrl` file containing mappings and labels, not device identifiers. Use desktop save/open dialogs and Android sharing, document selection and file opening. Validate actions and confirm controller assignments before importing as a new profile.

- Initiate optional local profile synchronization from Chrome settings. Discover the Android app on the same Chromebook and require pairing. Offer per-profile push and pull, two-way sync, explicit conflict resolution and deletion confirmation. Preserve local selection and device identities. Never require Android for browser playback.

## Gesture timing

Choose one hold behavior per button: Single only, Repeat or Long press. The streaming example maps + to right arrow and − to left arrow, with Repeat on both. Double-click and the per-controller combination are off until assigned. Timing and long-press feedback apply to all controllers.

| Setting | Default | Configuration |
| --- | ---: | --- |
| Hold threshold | 250 ms | 100–2,000 ms, starts repeats or triggers the alternate action |
| Repeat interval | 50 ms | 20–1,000 ms |
| Double-click window | 250 ms | 100–500 ms after release |
| Combination window | 150 ms | 50–500 ms, no longer than the hold threshold |
| Recognition beep | On for long presses | Optional, adjustable volume |

### Adjusting and testing a mapping

- Let users edit each timing value in milliseconds, including the double-click window. Validate values before applying them. Show which settings are active and the resulting time from button-down to the first repeat. Preserve inactive values when switching modes, but do not apply them.
- Provide a **Test** mode for unsaved settings using the connected controller and the same gesture processing as normal operation. Show button-down and release, measured hold duration, recognized gestures, and a timestamp and running count for each action that would be sent. Play the configured feedback, but suppress external actions so testing cannot seek, change volume or type into another app.
- Let users clear the results, adjust values and retry without reconnecting. Cancel pending gestures and repeats when changing settings or leaving the test. Require a fresh press before resuming output. Save settings per mapping across restarts, or discard edits to restore the previous settings. Offer a reset to defaults.

### Single presses and holds

- With no competing gesture, dispatch on button-down. Do not wait for release, debounce away rapid taps, or start a double-click wait when double-click is disabled. Suppress duplicate notifications, not distinct presses.
- Measure elapsed time from the initial press with a monotonic clock. The BC2's own hold notification must not restart the timer, generate another press or trigger a second beep.
- **Single only:** Send just one action regardless of hold duration.
- **Repeat:** Send the initial action immediately. Repeat at the hold threshold and each interval after that, with no beep. Defaults: 0, 250, 300, 350 ms and so on.
- **Long press:** A short release sends the single action. Reaching the threshold instead sends the alternate action once, with recognition feedback. Do not also send the single action or start repeats.
- **Release:** Stop any active repeat immediately. A release must not add a final repeat.
- Keep the beep short and audible without pausing or interrupting streaming audio. Optional vibration on supported devices and an in-app highlight should be independently selectable.

### Competing gestures

When double-click is mapped, wait to distinguish one tap from two and do not also send the single action for a recognized double-click. When a combination is mapped, recognize overlapping button presses in either order and suppress both individual actions for that combination. Never require a prolonged two-button hold: the BC2 uses that for reset.

Explain delays when enabling a competing gesture. A combination takes priority over double-click, then the selected hold behavior. If the first press is delayed until the repeat deadline, send once then wait a full interval before repeating. Competing gestures must not delay the default rapid-tap path.

## Connection and recovery

- Maintain each selected controller's BLE connection and notification subscription in the background while another app has focus. Reconnect independently; a missing controller must not delay use of the other.
- On disconnect, stop that controller's repeats, cancel its pending gestures and timers, clear its button state and release keys unless still held by the other controller. Resume scanning and subscribe again on reconnect. Do not replay stale actions or assume counters start at zero.
- Allow normal device sleep without artificial keep-alives. Test waking after 30 minutes idle, including whether the first press is delivered. Do not manufacture a press if it was not received.
- Show connection status and battery percentage per controller; the standard Battery Level characteristic can supply an initial reading.

## Acceptance checks

1. With double-click and combinations off, nine rapid taps yield nine immediate actions, including across counter rollover. Both quick and ordinary releases work; neither adds an action.
2. With Repeat, a 375 ms hold yields four actions (0, 250, 300, 350 ms) and no beep. With Single only, the same hold yields just one action.
3. With Long press, release at 249 ms for one single action and no beep. At 250 ms or longer expect only the alternate action and one beep if enabled.
4. In Test mode, set the shared threshold to 350 ms and interval to 100 ms. A 525 ms hold on a repeating button should show actions at 0, 350 and 450 ms without a beep. A long-press button should fire once at 350 ms. Verify no external dispatch, discard, save across restart and reset to defaults.
5. A hold mapped to an alternate action produces that action once and no single action. A mapped double-click or brief two-button combination produces only its assigned action.
6. Disconnect during a hold, repeat or pending double-click. No delayed action or stuck key survives the disconnect. After reconnection, the next new press works once.
7. Validate the Chromebook playback test with the remote, including nine rapid skips, background operation, uninterrupted streaming audio during feedback and recovery from sleep.
8. With accessibility off, check each of the six media mappings in Test mode and then against a player that supports the command. Verify one command per tap, media volume changes without ringer changes, and no external effects in Test mode. Record which commands each target streaming app honors.
9. Replay the same captured notifications under two device identities, interleaving presses and matching counter values. Verify distinct mappings, independent timers, no cross-device combinations and uninterrupted use of one controller when the other disconnects mid-hold. Reconnect in reverse order and verify assignments persist.
10. When a second BC2 is available, repeat the two-controller checks on hardware, including simultaneous background input and independent sleep/wake. Replay alone cannot verify concurrent BLE connections.
