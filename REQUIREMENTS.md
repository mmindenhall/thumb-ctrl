# Thumb Ctrl requirements

Thumb Ctrl maps physical Bluetooth controller buttons to configurable keyboard or system actions. The first controller is the [CYCPLUS BC2](devices/cycplus-bc2/PROTOCOL.md). No trainer, account, subscription or cloud service should be required. The project is intended for public release under the [MIT license](LICENSE). Use original implementations based on device observations or suitably licensed specifications; do not copy BikeControl code.

## Primary use case

Control the **Play Store version of YouTube TV on a Chromebook** while rowing, with the streaming app in front and Thumb Ctrl in the background. A physical keyboard's right and left arrows already skip forward and back 15 seconds on this setup. The goal is to reproduce those actions, not to control a browser tab or calculate a playback position.

The key precision test is skipping an NFL commercial break: **nine rapid + taps must dispatch exactly nine right-arrow actions**, without waiting for a possible double-click. That is 2 minutes 15 seconds if the player accepts each skip. Count dispatches separately from actual playback changes.

## Platform scope

Flutter is the preferred UI framework, not a final dependency decision. Share gesture handling across controllers and platforms. Present only actions the selected output method supports. The following are planned capabilities, not hardware test results.

| Target | Intended output and distribution |
| --- | --- |
| Android, including ChromeOS Android runtime | Downloadable APK. A user-enabled accessibility service sends supported system actions to the foreground Android app. Prioritize D-pad left and right; also consider up, down, select, back, home and recents. Media controls are separate. Do not promise arbitrary keyboard injection. |
| macOS | Downloadable app. Configurable keyboard keys and modifier combinations to the focused app via `CGEvent`, with Accessibility permission. |
| Windows | Downloadable app. Configurable keyboard keys and modifier combinations via `SendInput`, subject to Windows privilege restrictions. |
| iOS | Test Bluetooth input and gesture recognition. Provide Xcode build, signing and installation instructions for personal devices rather than a downloadable build. No general key dispatch to other apps on the same device. |

**First feasibility test:** On the actual Chromebook, check for Android 13+ (API 33) and availability of the [D-pad accessibility actions](https://developer.android.com/reference/android/accessibilityservice/AccessibilityService#GLOBAL_ACTION_DPAD_LEFT). With YouTube TV focused, test `performGlobalAction` for left and right from the background. Verify playback moves 15 seconds in the expected direction, not just that Android accepts the request. Check other installed streaming apps separately. BikeControl's trial does not provide this test.

If local dispatch fails, evaluate a phone acting as a Bluetooth keyboard for the Chromebook. This requires a second device and is not a confirmed capability. A browser extension would not control the target Play Store apps.

### Android media controls

Offer six independently assignable actions on Android and ChromeOS. Media-only mappings must not require enabling the accessibility service.

- **Play/Pause, Stop, Previous, Next:** Send a media key press and release via [Android AudioManager](https://developer.android.com/reference/android/media/AudioManager). Android routes playback commands to a media session, not necessarily the foreground app. A player may ignore unsupported commands. Previous and Next are not substitutes for 15-second seeks.
- **Volume Up, Volume Down:** Adjust media volume by one system step per action, not ringer volume. Respect device volume limits.

Default repeat to off for media mappings. Allow users to enable repeat for volume adjustments. Test mode must preview actions without affecting playback or system volume.

## Controller assignments

Support one BC2 or two connected to the same host at once, for example one under each thumb on a rowing handle or handlebars. A second controller is optional. Concurrent hardware operation has not yet been verified.

- Let the user identify each controller by pressing a button without firing its mapping, and give it a label such as Left or Right. Remember assignments by device identity, not model name, discovery order or connection order.
- Map each controller's + and − independently, including timing settings. For example, map the left controller to rewind and forward and the right to volume down and up. Show the controller label alongside each event in Test mode.
- Track counters, holds, repeats, double-clicks and combinations separately per controller. Identical packets from different controllers are separate inputs. A + on one and a − on the other must not trigger a two-button combination.

## Gesture timing

Configure mappings per button. The streaming example maps + to right arrow and − to left arrow, with repeat enabled on both. **Long-press recognition is off by default.** Repeat is a separate setting: a held button can repeat like a keyboard key without recognizing a long-press gesture. Turn off both settings for exactly one action per press, regardless of duration. These are app settings, not BC2 firmware parameters.

| Setting | Proposed default | Configuration |
| --- | ---: | --- |
| Long-press recognition | Off | When enabled, threshold defaults to 500 ms after button-down; adjustable 200–2,000 ms |
| First repeat without recognition | 500 ms after button-down | Adjustable independently of the recognition threshold |
| Grace period with recognition | 300 ms after recognition | Adjustable separately from recognition and repeat rate |
| Repeat interval | 50 ms | 20–1,000 ms per mapping |
| Double-click | Off | Enable only when assigned; window 300 ms, adjustable 100–500 ms |
| Two-button combination | Off | Optional action, e.g. play/pause |
| Recognition beep | On for long presses | Optional, adjustable volume |

### Adjusting and testing a mapping

- Let users edit each timing value in milliseconds, including the double-click window. Validate values before applying them. Show which settings are active and the resulting time from button-down to the first repeat. Preserve inactive values when switching modes, but do not apply them.
- Provide a **Test** mode for unsaved settings using the connected controller and the same gesture processing as normal operation. Show button-down and release, measured hold duration, recognized gestures, and a timestamp and running count for each action that would be sent. Play the configured feedback, but suppress external actions so testing cannot seek, change volume or type into another app.
- Let users clear the results, adjust values and retry without reconnecting. Cancel pending gestures and repeats when changing settings or leaving the test. Require a fresh press before resuming output. Save settings per mapping across restarts, or discard edits to restore the previous settings. Offer a reset to defaults.

### Single presses and holds

- With no competing gesture, dispatch on button-down. Do not wait for release, debounce away rapid taps, or start a double-click wait when double-click is disabled. Suppress duplicate notifications, not distinct presses.
- Measure elapsed time from the initial press with a monotonic clock. The BC2's own hold notification must not restart the timer, generate another press or trigger a second beep.
- **Repeat without long-press recognition:** Send the initial action immediately. Use only the first-repeat delay, with no recognition beep or grace period. At the proposed defaults, actions occur at 0, 500, 550, 600 ms and so on.
- **Repeat with long-press recognition:** Send the initial action immediately. At the recognition threshold, beep once if enabled. Wait the full grace period before repeating. With the proposed values, the initial action is at 0 ms, the beep at 500 ms, and repeats at 800, 850, 900 ms and so on. Releasing during the grace period leaves only the initial action. Do not add the first-repeat delay from the other mode.
- **Alternate action mode:** A short release sends the single action. Reaching the threshold instead sends the alternate action once, with recognition feedback. Do not also send the single action or start repeats.
- **Release:** Stop any active repeat immediately. A release must not add a final repeat.
- Keep the beep short and audible without pausing or interrupting streaming audio. Optional vibration on supported devices and an in-app highlight should be independently selectable.

### Competing gestures

When double-click is mapped, wait to distinguish one tap from two and do not also send the single action for a recognized double-click. When a combination is mapped, recognize overlapping button presses in either order and suppress both individual actions for that combination. Never require a prolonged two-button hold: the BC2 uses that for reset.

Explain any delay to single presses when enabling a competing gesture. The exact overlap window and precedence when several optional gestures are enabled together remain open. They must not delay the default rapid-tap path.

## Connection and recovery

- Maintain each selected controller's BLE connection and notification subscription in the background while another app has focus. Reconnect independently; a missing controller must not delay use of the other.
- On disconnect, stop that controller's repeats, cancel its pending gestures and timers, clear its button state and release keys unless still held by the other controller. Resume scanning and subscribe again on reconnect. Do not replay stale actions or assume counters start at zero.
- Allow normal device sleep without artificial keep-alives. Test waking after 30 minutes idle, including whether the first press is delivered. Do not manufacture a press if it was not received.
- Show connection status and battery percentage per controller; the standard Battery Level characteristic can supply an initial reading.

## Acceptance checks

1. With double-click and combinations off, nine rapid taps yield nine immediate actions, including across counter rollover. Both quick and ordinary releases work; neither adds an action.
2. With recognition off by default and repeat enabled, a 625 ms hold yields four actions (0, 500, 550, 600 ms) and no beep. With repeat also off, the same hold yields just one action.
3. Enable recognition and repeat with the proposed timings. Release at 400 ms yields one action and no beep; release at 650 ms yields one action and one beep; release at 925 ms yields four actions and one beep. No later actions occur.
4. In Test mode, set the threshold to 700 ms, grace period to 200 ms and interval to 100 ms. A 1,050 ms hold should show one beep at 700 ms and actions at 0, 900 and 1,000 ms, with no external dispatch. Disable recognition and set the first-repeat delay to 350 ms. A 525 ms hold should show actions at 0, 350 and 450 ms without a beep. Verify discard, save across restart and reset to defaults.
5. A hold mapped to an alternate action produces that action once and no single action. A mapped double-click or brief two-button combination produces only its assigned action.
6. Disconnect during a hold, grace period, repeat or pending double-click. No delayed action or stuck key survives the disconnect. After reconnection, the next new press works once.
7. Validate the Chromebook playback test with the remote, including nine rapid skips, background operation, uninterrupted streaming audio during feedback and recovery from sleep.
8. With accessibility off, check each of the six media mappings in Test mode and then against a player that supports the command. Verify one command per tap, media volume changes without ringer changes, and no external effects in Test mode. Record which commands each target streaming app honors.
9. Replay the same captured notifications under two device identities, interleaving presses and matching counter values. Verify distinct mappings, independent timers, no cross-device combinations and uninterrupted use of one controller when the other disconnects mid-hold. Reconnect in reverse order and verify assignments persist.
10. When a second BC2 is available, repeat the two-controller checks on hardware, including simultaneous background input and independent sleep/wake. Replay alone cannot verify concurrent BLE connections.
