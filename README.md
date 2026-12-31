<img src="assets/mark.png" alt="Thumb Ctrl logo: a thumbs-up with a plus sign" width="120">

# Thumb Ctrl

Thumb Ctrl lets you use a [CYCPLUS BC2](https://www.cycplus.com/products/bc2-shifter) as a general-purpose Bluetooth remote. The BC2 is a small two-button controller made for virtual shifting. With Thumb Ctrl, its + and − buttons can skip a commercial, pause a show, change the volume or press a keyboard shortcut.

It talks to the BC2 directly over Bluetooth. You don't need a particular trainer, an account or a cloud service.

## Why I built this

I wanted to use one BC2 with whatever device I happened to be exercising in front of:

- **Cycling:** I ride a Wahoo KICKR CORE 2 with MyWhoosh on my MacBook Pro.
- **Rowing:** I have a Concept2 rower with a Chromebook tablet attached to it. While I row, I watch a recording on YouTube TV or something on a streaming service.

Reaching for the tablet in the middle of a rowing stroke doesn't work very well. I wanted to attach the BC2 to the rowing handle so I could pause, resume, rewind and fast-forward without letting go.

Controlling streaming media and virtual shifting on a trainer are the two things I built Thumb Ctrl for, but the apps aren't limited to those. In Chrome, the BC2 can control video and audio in any tab or web app. On a Mac or PC, it can control any app that responds to keyboard shortcuts or media keys. On Android, it can control any app that responds to media controls or to navigation buttons such as left, right and select.

## Which version do I need?

Find what you want to control. You may need more than one version: I use the Chrome extension for YouTube TV and the Android app for Netflix, on the same Chromebook.

| What you want to control | What to install |
| --- | --- |
| Anything playing in Chrome on a **Chromebook**, in a tab or a web app such as YouTube TV | [Chrome extension](#chrome-extension) |
| An **Android** streaming app on a Chromebook, such as Netflix | [Android app](#android-app) |
| Anything playing in a browser on a **Mac or PC** | In Chrome, the [Chrome extension](#chrome-extension). In any browser, the [macOS or Windows app](#macos-and-windows-apps), if the site supports keyboard shortcuts or media keys. (Neither has been tested this way.) |
| A streaming app on an **Android phone or tablet**, including the YouTube apps | [Android app](#android-app) (should work, not tested) |
| MyWhoosh, or any other **Mac** app with keyboard shortcuts | [macOS app](#macos-and-windows-apps) |
| Any **Windows** app with keyboard shortcuts | [Windows app](#macos-and-windows-apps) (builds, but has never been run) |
| Anything on an **iPhone or iPad** | Not supported |

### On a Chromebook, check what kind of app you have

When I started, I thought all the streaming apps on my Chromebook were Android apps, including YouTube TV, YouTube and YouTube Music. They have launcher icons and open in their own windows, just like Android apps. So I built an Android app first. It worked with Netflix, but it couldn't control YouTube TV.

It turned out that YouTube TV, YouTube and YouTube Music are **Progressive Web Apps (PWAs)** on my Chromebook. A PWA is a website that Chrome installs and runs in its own window. Even the Play Store can install one: YouTube Music's package on my Chromebook is named `com.google.android.apps.youtube.music.pwa`. An Android app can't send navigation commands to a Chrome window, which is why there's now a Chrome extension too.

To check an app, open `chrome://web-app-internals` in Chrome and search the page for its name:

- **It's listed:** it's a web app. Use the extension.
- **It isn't listed:** it's probably an Android app. Use the Android app.

## What has been tested

This is an early project, tested with one BC2 on my own devices.

| Version | Status |
| --- | --- |
| Chrome extension on a Chromebook | **Works.** Tested with a BC2, including the installed YouTube TV web app and keyboard shortcuts. |
| Android app on a Chromebook | **Works.** Seeking and play/pause tested in Netflix. Volume buttons have no effect on my Chromebook, because ChromeOS controls the volume itself. |
| macOS app | **Runs** on my MacBook Pro and connects to the BC2. Shifting in MyWhoosh hasn't been confirmed yet. |
| Chrome extension on Mac, Windows or Linux | Not tested with a BC2. Playback and keyboard shortcuts worked on YouTube and Vimeo in an automated test on a Mac, so I expect it to work in desktop Chrome. |
| Android app on a phone | Not tested. I expect it to work much as it does on the Chromebook. |
| Windows app | Builds, but has never been run. |
| Two BC2s at once | Supported in the software, but not tested with two real controllers. |

If you try one of the untested combinations, please [open an issue](https://github.com/mmindenhall/thumb-ctrl/issues) and say how it went.

## Getting started

Download the version you need from the [latest release](https://github.com/mmindenhall/thumb-ctrl/releases):

| Version | File |
| --- | --- |
| Chrome extension | `ThumbCtrl-<version>-chrome.zip` |
| Android app | `ThumbCtrl-<version>-android.apk` |
| macOS app | `ThumbCtrl-<version>-macos.zip` |
| Windows app | `ThumbCtrl-<version>-windows-x64-unsigned.zip` |

The Windows app isn't signed yet, so Windows will probably show a SmartScreen warning the first time you open it. Choose **More info**, then **Run anyway**. You can also [build Thumb Ctrl yourself](docs/development.md#build-and-test).

### Before you connect

- **Connect the BC2 to one thing at a time.** While one app or device is connected to it, others can't find it. If it's missing, disconnect it elsewhere or turn off Bluetooth on the other device.
- **Don't hold both buttons for five seconds.** That resets the BC2.

### Chrome extension

1. Unzip `ThumbCtrl-<version>-chrome.zip` into a folder you'll keep.
2. Open `chrome://extensions`, turn on **Developer mode**, click **Load unpacked** and select that folder.
3. If Thumb Ctrl asks you to enable background Bluetooth, open `chrome://flags/#enable-web-bluetooth-new-permissions-backend`, choose **Enabled** and restart Chrome. This is an experimental setting that affects all of Chrome. You can set it back to **Default** at any time, but the extension needs it to connect.
4. In Thumb Ctrl's settings, click **Add controller**, tap a BC2 button to wake it, and choose it from the list.
5. Close the settings and start watching. The extension controls whatever is playing in the active tab or web app.

Chrome will say that the extension can read and change your data on all websites. It needs that permission to control the player on any site. It only looks for a player when you press a button, and it doesn't collect or send any data.

To begin with, the buttons do this:

| Button | Action |
| --- | --- |
| Tap + | Forward 15 seconds |
| Tap − | Back 15 seconds |
| Hold either one | Play or pause |

### Android app

1. Install the APK. On a phone, open the file and allow the installation. On a Chromebook, you'll need to [install it with ADB](docs/user-guide.md#install-on-a-chromebook).
2. Open Thumb Ctrl and choose **Open Accessibility settings**, then enable Thumb Ctrl. Android requires this for the left and right buttons, which also need Android 13 or newer. Play/pause works without it.
3. Tap **Add controller**, allow Bluetooth access, wake the BC2 and choose it.
4. Open your streaming app and try it.

To begin with, + sends Right and − sends Left, and holding a button repeats. In Netflix, that skips 10 seconds each time. To pause from the BC2, choose **Edit mappings**, set a button's hold behavior to **Long press** and pick **Play / pause**.

If you use the extension on the same Chromebook, turn off **Auto-connect controllers** in the Android app's settings when you want the extension to have the BC2. You can also [sync your profiles](docs/user-guide.md#sync-profiles-between-chrome-and-android) between the two.

### macOS and Windows apps

1. Unzip the package and open Thumb Ctrl. On Windows, keep all the unzipped files together.
2. On a Mac, allow Bluetooth access. Then choose **Open Accessibility settings** and enable Thumb Ctrl, so that it can press keys for you.
3. Click **Add controller**, wake the BC2 and choose it.
4. Click **Edit mappings** and record a keyboard shortcut or choose a media control for each button.
5. Leave Thumb Ctrl running and switch to the app you want to control.

For virtual shifting in MyWhoosh, assign its [keyboard shortcuts](https://mywhoosh.com/myshift-mywhooshs-virtual-shifting-explained), **I** and **K**, to the two buttons.

## Making it your own

Every version lets you:

- Assign different actions to a tap, a double-click, a long press and both buttons together.
- Assign keyboard shortcuts, except on Android. The desktop apps press real keys. The Chrome extension can only [simulate them](docs/user-guide.md#keyboard-shortcuts), which works on many sites but not all.
- Save sets of mappings as named profiles, such as one for Netflix and another for Disney+, and switch between them.
- Try out your mappings in a test mode that doesn't affect what's playing.
- Adjust the timing, and choose a light or dark theme.

The [user guide](docs/user-guide.md) covers all of this, along with troubleshooting.

## Using a different controller

The BC2 is the only controller supported today, but Thumb Ctrl can be extended to support similar Bluetooth devices without much work. The main requirement is that you can capture the device's button presses in an app like [Bluetility](https://github.com/jnross/Bluetility), a free Bluetooth Low Energy browser for the Mac. That's how I worked out what the BC2 sends.

If you have a controller you'd like to use, [open an issue](https://github.com/mmindenhall/thumb-ctrl/issues) and attach your captures. The [BC2 protocol notes](devices/cycplus-bc2/PROTOCOL.md) show what's useful: single presses, holds, double-clicks and quick taps of each button, recorded separately.

## For developers

The native apps are written in Flutter, and the extension reuses the same gesture code.

- [Building, testing and releasing](docs/development.md)
- [Requirements and acceptance checks](REQUIREMENTS.md)
- [BC2 Bluetooth protocol notes](devices/cycplus-bc2/PROTOCOL.md), including recorded button presses

## License

[MIT](LICENSE). Flutter and the other packages used by the apps have their own licenses, which you can view in the app's settings.

Thumb Ctrl is an independent project. It isn't affiliated with CYCPLUS or any of the other companies mentioned here.
