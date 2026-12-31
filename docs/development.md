# Building, testing and releasing

## Build and test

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

The [requirements and ten acceptance checks](../REQUIREMENTS.md) include timing, disconnects, streaming, volume, sleep and multi-device tests. [BC2 protocol observations](../devices/cycplus-bc2/PROTOCOL.md) link to the raw replay fixtures. Replay uses synthetic timing; the captures have no timestamps. Validate with hardware as well:

- Reset dispatch counts, focus the player, tap + nine times rapidly. Record the count (expected nine), seek distance (135 seconds if all are honored) and any focus or audio changes. Check all six media commands with Accessibility off, first in Test and then live. Record which the player honors.
- Disconnect during repeat and verify it stops. Leave the remote idle for 30 minutes, then check reconnection time, whether the wake press arrives and whether the next tap works once. Repeat with another physical BC2, reversed connection order and overlapping input. One-device tests cannot establish simultaneous BLE operation.
- On each desktop, record a shortcut, then use a text editor to verify single taps, modifiers, timed repeats and foreground focus. Verify denied permissions and reconnect behavior. Check System, Light and Dark in Settings.

## Releases

Releases take two manual steps in the **Actions** tab. Pushes and tags never start either one.

1. **[Build](../.github/workflows/release.yml)** tests the code and packages all four versions. Enter a version (`major.minor.patch`) and a build number higher than any you've released, because Android refuses to install a lower one. The packages are attached to the run for testing.
2. **[Publish release](../.github/workflows/publish.yml)** turns a successful build into a draft release without rebuilding it. Leave the run ID blank to use the latest successful build of `main`, or enter the number at the end of a build's URL. Then open the draft in GitHub Releases, edit the notes and choose **Publish release**. GitHub creates the `v<version>` tag at that point.

Publish release refuses a build that failed, that comes from a commit not on `main`, that lacks a signed Android or notarized Mac package, or whose version already has a release or draft. Delete the old draft to replace it. GitHub deletes build packages after 90 days by default, so publish before then.

### Signing

- Without credentials, a build produces the Chrome extension, a debug APK, an ad-hoc Mac ZIP and an unsigned Windows ZIP.
- Android uses the secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`. Local release builds use `ANDROID_KEYSTORE_PATH` instead of the base64 secret. Keep the keystore backed up: without it, installed copies can't be updated.
- For Developer ID signing and notarization configure `MACOS_P12_BASE64`, `MACOS_P12_PASSWORD`, `MACOS_SIGNING_IDENTITY`, `APPLE_API_KEY_P8`, `APPLE_API_KEY_ID`, `APPLE_API_ISSUER_ID`. Use a Developer ID Application identity including its private key, and an App Store Connect team API key for notarization. For an exportable Windows signing identity use `WINDOWS_PFX_BASE64`, `WINDOWS_PFX_PASSWORD`. Hardware-backed or cloud certificates require the issuer's signing integration instead. Never commit keys. Configure secrets only for trusted workflow code.

Platform references: [Android accessibility actions](https://developer.android.com/reference/android/accessibilityservice/AccessibilityService), [background BLE](https://developer.android.com/develop/connectivity/bluetooth/ble/background), [AudioManager](https://developer.android.com/reference/android/media/AudioManager), [Core Bluetooth](https://developer.apple.com/documentation/corebluetooth), [CGEvent](https://developer.apple.com/documentation/coregraphics/cgevent), [Windows GATT](https://learn.microsoft.com/en-us/windows/apps/develop/devices-sensors/gatt-client), [SendInput](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-sendinput), [manual workflows](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow).

