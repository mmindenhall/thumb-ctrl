# Thumb Ctrl

Map one or two CYCPLUS BC2 Bluetooth controllers to Chrome playback, desktop shortcuts on macOS and Windows, or Android navigation and media controls. No account, cloud service or trainer required.

## Chrome extension

Use the extension for **YouTube TV on a Chromebook**, including the installed web app. Use the Android app for Play Store players such as Netflix. Playback in Chrome works without the Android app running.

1. Unzip the Chrome release archive to a permanent folder. Open `chrome://extensions`, turn on **Developer mode**, choose **Load unpacked** and select the folder containing `manifest.json`. When upgrading, replace the contents in that same folder and click **Reload** to retain settings.
2. If prompted, open `chrome://flags/#enable-web-bluetooth-new-permissions-backend`. Set **Use the new permissions backend for Web Bluetooth** to **Enabled**. Save your work and restart when prompted. This experimental setting affects the entire browser; restore **Default** and restart to undo it. Background Bluetooth requires Chrome to expose `getDevices()`. If the setting is unavailable and Chrome does not expose it, this extension cannot connect.
3. Disconnect other BC2 clients. Open Thumb Ctrl → **Settings → Controllers → Add controller**, wake the BC2 and choose it. Close settings and focus YouTube TV, YouTube or YouTube Music. No pinned tab is needed. The toolbar popup switches profiles and connects or disconnects remembered controllers. Disconnect persists until you choose Connect.
4. The YouTube TV profile seeks 15 seconds per tap and toggles playback when either button is held for 250 ms. Volume changes affect the player, not system volume. Seek limits depend on recordings, ads and the live edge. Track changes need player controls. Playback commands are restricted to the focused player on `tv.youtube.com`, `www.youtube.com` and `music.youtube.com`.
5. Use **Profiles** for named mappings, `.thumbctrl` files and manual switching. **Test buttons** suspends playback until you leave the section or close settings. **Gestures** previews timing changes without saving. **Diagnostics** reports packet gaps, actions and player responses.

### Optional Android sync on the same Chromebook

In Thumb Ctrl for Android → **Settings**, turn off **Auto-connect controllers** before using the extension with the same BC2. Turn on **Chrome profile sync**, then **Pair with Chrome**. In extension settings → **Android sync**, enter the eight-digit code within two minutes. Open Android again if discovery fails. Pairing is not needed for playback.

Choose a direction per profile and **Apply chosen**, or use **Sync all** to copy new and changed profiles in both directions. Resolve conflicting versions or keep both. Deletions require confirmation. Match controllers by order; check the assignments if you paired them in a different order. Active selection, Bluetooth IDs, labels, feedback and appearance stay local. Timing sync is optional. Unsupported mappings must be changed or skipped.

The Android service uses authenticated HTTP over the internal ChromeOS link at `100.115.92.2:38471`, accepting only `100.115.92.1`. It does not use a cloud relay or listen on the Wi-Fi address. The connection is not encrypted. The service can keep running in the background; turn off **Chrome profile sync** to stop it, or **Revoke access** to invalidate the pairing. Use `.thumbctrl` files if your Chromebook has a different network layout.

## Start here

1. **On a Chromebook, check output before pairing.** In Diagnostics, check for Android API 33 or newer. Open Accessibility settings and enable Thumb Ctrl for navigation. Sideloaded apps may require *App info → More → Allow restricted settings*; managed devices can prohibit this. The service does not request window contents. Media controls work without it.
2. In an Android streaming app, play a recording away from the ends. Choose **Send Right** in Diagnostics, then return to the player within five seconds. Check the seek distance. Repeat for Left. Android navigation cannot control a Chrome window.
3. Wake the BC2, disconnect other Bluetooth clients, and choose **Add controller**. Allow Bluetooth access. On older Android versions scanning also needs Location. **Identify** temporarily suppresses commands while you press a button. Assign a distinct name in **Edit mappings**.
4. The defaults are + → Right and − → Left, repeating after 250 ms and every 50 ms thereafter. On Android without D-pad support choose a media action instead. Media transport follows the active media session, which may differ from the focused app. Volume affects media only.
5. Use **Test** to inspect unsaved mappings without typing or changing playback. Feedback still plays. Clear, try again, adjust and save or discard. Editing and testing pause output for both controllers. Release held buttons before resuming.
6. Keep the desktop app running, minimized if desired. On macOS grant Accessibility in Privacy & Security; ad-hoc rebuilds may require granting it again. Windows blocks shortcuts to higher-privilege apps. Shortcuts are discrete presses and releases, not sustained OS key holds. Repeats send additional taps. Key positions assume a US keyboard. Android uses a connected-device foreground service; open the app after reboot.

### Manual profiles

Use **Active profile** on Controllers to switch mappings for both controllers without reconnecting. Your existing mappings start in **Default**. **Manage** lets you create a profile with default arrow mappings, duplicate the active profile, rename it or delete it with confirmation. Creating or duplicating switches to the new profile. The last remaining profile cannot be deleted.

**Edit mappings** changes actions only in the selected profile. Controller names, connections, gesture settings and appearance are shared. Forgetting a controller removes its mappings from every profile. Switching cancels pending gestures and repeats; release any held buttons and press again. Thumb Ctrl remembers your selection on restart.

**Transfer a profile** — On macOS or Windows, choose **Manage → Export profile** to save a `.thumbctrl` file. On Android, choose **Manage → Share profile** and select Drive or another destination. Files include the profile name, controller labels and mappings, not Bluetooth IDs or global settings.

To import, add the target controllers first. Choose **Manage → Import profile** and select the file. On Android you can also open the file with Thumb Ctrl from Files or Drive. If ChromeOS doesn't offer Thumb Ctrl, use the in-app picker and choose Drive, or download the file and select it from Downloads. Review the actions and controller assignments, choose an unused name and select **Import**. Unsupported actions (for example a desktop keyboard shortcut on Android) prevent import. Only import shortcuts you trust.

### Gestures

Choose one hold behavior per button: **Single only** sends once, **Repeat** sends additional taps while held, and **Long press** sends either the single action on short release or an alternate action at the hold threshold. In **Settings → Gestures**, adjust timing and feedback for all controllers together. The hold threshold and double-click window both start at 250 ms and can be adjusted separately. Existing mappings retain their actions and use the shared timings instead of old per-button delays.

**Never hold both buttons for five seconds. That resets the BC2.** A brief overlap within 150 ms takes priority over double-click, then the selected hold behavior. Enabling a combination delays individual actions until release or the overlap deadline. Double-click waits after the first tap's release. Leave both off for immediate presses in Single only and Repeat modes.

### Desktop media controls

In **Edit mappings**, choose a gesture, then select Previous track, Play / pause, Next track, Mute, Volume down or Volume up. These send system media keys, not ordinary F7–F12 shortcuts. The system chooses the player; track changes are not timed seeks. Mute and volume affect system output. Repeat starts off and can be enabled for volume. Choose **Keyboard shortcut** for a regular function key or modifier combination.

## Build and verify

Use Flutter 3.50.4 stable and the native SDKs for the target. Windows needs Visual Studio's Desktop development with C++ workload and Windows SDK 19041 or later. Build macOS on a Mac and Windows on Windows.

```sh
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter run -d macos
flutter build apk --debug
flutter build windows --release
# Chrome: Bash, Node 22.12+, jq, zip and rsync. Load build/extension, not extension/.
node --test test/*.test.mjs
bash tool/build_extension.sh
```

Install `build/app/outputs/flutter-apk/app-debug.apk` on a development device configured for Android debugging, e.g. `adb install -r build/app/outputs/flutter-apk/app-debug.apk`. Debug builds from different signing keys cannot upgrade each other. Back up settings before uninstalling. Use a release build for background and latency validation.

The [requirements and ten acceptance checks](REQUIREMENTS.md) include timing, disconnects, streaming, volume, sleep and multi-device tests. [BC2 protocol observations](devices/cycplus-bc2/PROTOCOL.md) link to the raw replay fixtures. Replay uses synthetic timing; the captures have no timestamps. Validate with hardware as well:

- Reset dispatch counts, focus the player, tap + nine times rapidly. Record the count (expected nine), seek distance (135 seconds if all are honored) and any focus or audio changes. Check all six media commands with Accessibility off, first in Test and then live. Record which the player honors.
- Disconnect during repeat and verify it stops. Leave the remote idle for 30 minutes, then check reconnection time, whether the wake press arrives and whether the next tap works once. Repeat with another physical BC2, reversed connection order and overlapping input. One-device tests cannot establish simultaneous BLE operation.
- On each desktop, record a shortcut, then use a text editor to verify single taps, modifiers, timed repeats and foreground focus. Verify denied permissions and reconnect behavior. Check System, Light and Dark in Settings.

## Manual releases

[Build or draft release](.github/workflows/release.yml) has only `workflow_dispatch`. GitHub requires the workflow to exist on the default branch before it can be dispatched. Once available, choose the reviewed ref in Actions, enter `major.minor.patch` and a monotonically increasing build number, and leave **Create a draft** off for build artifacts only. No pushes or tags trigger releases.

- With no credentials, build-only runs produce an unpacked Chrome extension ZIP, a debug APK, an ad-hoc Mac ZIP and an unsigned Windows x64 ZIP. Keep the whole extracted Windows folder together. Security warnings are expected for untrusted builds.
- Before drafting, create and back up a permanent Android keystore. Configure Actions secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`. Local release builds use `ANDROID_KEYSTORE_PATH` instead of the base64 secret. Do not distribute unsigned APKs.
- For Developer ID signing and notarization configure `MACOS_P12_BASE64`, `MACOS_P12_PASSWORD`, `MACOS_SIGNING_IDENTITY`, `APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_PASSWORD`. Use a Developer ID Application identity including its private key and an app-specific password. For an exportable Windows signing identity use `WINDOWS_PFX_BASE64`, `WINDOWS_PFX_PASSWORD`. Hardware-backed or cloud certificates require the issuer's signing integration instead. Never commit keys. Configure secrets only for trusted workflow code.
- Enable **Create a draft** and choose prerelease status. The workflow tests, builds, attaches the four packages and `SHA256SUMS`, and generates notes against the selected commit. Check signatures, downloads and hardware results, edit notes, then publish manually in GitHub Releases.

Platform references: [Android accessibility actions](https://developer.android.com/reference/android/accessibilityservice/AccessibilityService), [background BLE](https://developer.android.com/develop/connectivity/bluetooth/ble/background), [AudioManager](https://developer.android.com/reference/android/media/AudioManager), [Core Bluetooth](https://developer.apple.com/documentation/corebluetooth), [CGEvent](https://developer.apple.com/documentation/coregraphics/cgevent), [Windows GATT](https://learn.microsoft.com/en-us/windows/apps/develop/devices-sensors/gatt-client), [SendInput](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-sendinput), [manual workflows](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow).

## License

[MIT](LICENSE). Flutter and the Flutter-maintained UI and preferences packages retain their own licenses, available in Settings. Bluetooth and output use platform APIs directly.
