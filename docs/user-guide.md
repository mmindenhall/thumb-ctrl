# Thumb Ctrl user guide

Not sure which version to install? Start with the [README](../README.md#which-version-do-i-need).

- [Mappings and gestures](#mappings-and-gestures)
- [Profiles](#profiles)
- [Chrome extension](#chrome-extension)
- [Android app](#android-app)
- [macOS and Windows apps](#macos-and-windows-apps)
- [Sync profiles between Chrome and Android](#sync-profiles-between-chrome-and-android)
- [Troubleshooting](#troubleshooting)

## Mappings and gestures

Choose **Edit mappings** on a controller to assign its buttons. Each button has one hold behavior:

| Hold behavior | What happens |
| --- | --- |
| Single only | Sends the action once, however long you hold the button. |
| Repeat | Sends the action right away, then keeps sending it while you hold the button. |
| Long press | A short press sends the normal action. Holding sends a different action instead. |

**Repeat** works with keyboard shortcuts, navigation, skipping and volume. It isn't available for other media controls, such as play/pause and next track.

You can also assign an action to a double-click, or to pressing both buttons together. Each of these adds a short delay to single taps, because Thumb Ctrl has to wait to see what you do next. Leave them off if you want fast, repeated taps, such as when skipping commercials.

**Don't hold both buttons for five seconds. That resets the BC2.**

### Timing

Timing settings are under **Gestures** in the extension, or **Settings → Gestures** in the apps. They apply to every button and profile.

| Setting | Default | What it does |
| --- | ---: | --- |
| Hold threshold | 250 ms | How long to hold before a repeat or long press starts |
| Repeat interval | 50 ms | Time between repeats |
| Double-click window | 250 ms | How soon the second tap must follow the first |
| Combination window | 150 ms | How soon the second button must follow the first to count as both together |

### Test mode

**Test** in the apps, or **Test buttons** in the extension, shows each press and the action it would send, without affecting what's playing. You can test timing changes before you save them. In the apps, you can also test unsaved mappings. Feedback, such as the long-press beep, still plays.

### Two controllers

You can add up to two BC2s and map their buttons separately. In the apps, **Identify** shows which controller you're pressing without sending its action. Using two controllers at once hasn't been tested on real hardware.

## Profiles

A profile is a named set of mappings, so you can have one for Netflix and another for Disney+. Switch profiles with **Active profile**. You don't need to reconnect, but release any buttons you're holding first. Thumb Ctrl doesn't switch profiles automatically.

In the apps, use **Manage** to create, duplicate, rename or delete a profile. In the extension, use the **Profiles** section. Controller names, timing and appearance are shared by all profiles. Forgetting a controller removes its mappings from every profile.

### Share a profile

Profiles can be saved as `.thumbctrl` files. These contain the profile name, controller names and mappings, but not Bluetooth IDs or timing settings.

- **Chrome, macOS and Windows:** choose **Export profile**.
- **Android:** choose **Manage → Share profile**, then pick Drive or another destination.

To import a profile, choose **Import profile**. In the Android and desktop apps, you need to add your controllers first. On Android, you can also open the file from Files or Drive. If ChromeOS doesn't offer Thumb Ctrl, use **Import profile** and find the file from there.

You'll see the mappings before anything is saved, and an import never replaces an existing profile. A profile can't be imported if it uses actions that aren't available on your device, such as a Mac keyboard shortcut on Android. Only import keyboard shortcuts you trust.

## Chrome extension

- The extension controls video and audio on any site, either in a tab or as an installed web app. The tab or web app must be the active window.
- If a page has more than one player, the extension controls the one you can hear, or the one you last controlled if everything is paused.
- Forward and back always skip 15 seconds.
- You can close the settings page. The extension keeps its Bluetooth connection in the background.
- Click the toolbar icon to switch profiles, connect or disconnect. After you disconnect, the extension stays disconnected until you choose **Connect**.
- Volume actions change the player's volume, not the system volume.
- Seeking is limited by the player, for example during ads or at the live edge. Next and previous only work on YouTube, YouTube TV and YouTube Music, and only when the player shows those buttons. On other sites, try a [keyboard shortcut](#keyboard-shortcuts).
- Chrome won't start playback on a page you haven't used yet. Click the page once after opening it.
- Chrome doesn't let extensions control its own pages, such as settings, or the Chrome Web Store.
- To update, replace the files in the same folder, then click **Reload** on `chrome://extensions`. Your settings are kept.

### Keyboard shortcuts

To assign a site's keyboard shortcut to a button, choose **Keyboard shortcut…** in **Edit mappings**, then press the keys. For example, on YouTube you could use **Shift + N** for the next video, or **M** to mute. This is also worth trying on sites where the extension can't find the player.

Chrome doesn't let extensions press real keys, so these are simulated:

- They trigger shortcuts that belong to the site. Some sites ignore simulated keys.
- They can't type text, scroll the page or control Chrome itself.
- They can't switch to full screen, because Chrome requires a real key press or click for that.
- They go to whatever is selected on the page. If nothing happens, click the player or the page first.

For real key presses on a Mac or PC, use the desktop app.

Profile files with keyboard shortcuts can be shared between the extension and the desktop apps, except for the arrow keys and Home on their own. In the extension, a plain arrow key from a desktop profile becomes skip or volume. Android doesn't support keyboard shortcuts, so those profiles can't be synced with it.

### Why does it need an experimental setting?

To work without an open tab, the extension has to find your BC2 again in the background. Chrome doesn't allow that by default. The **Use the new permissions backend for Web Bluetooth** setting turns it on. If your version of Chrome doesn't have the setting and Thumb Ctrl still asks for it, the extension can't connect.

The setting affects Bluetooth permissions in the whole browser. To undo it, set it to **Default** and restart Chrome.

## Android app

### Install on a Chromebook

ChromeOS doesn't let you install an APK by opening it. You can use ADB from the Chromebook's own Linux terminal instead:

1. In ChromeOS Settings, turn on the **Linux development environment**.
2. Open **Linux development environment → Develop Android apps** and turn on **ADB debugging**. The Chromebook will restart. Turning this off later may require a factory reset.
3. Copy the APK into **Linux files**.
4. Open the Linux terminal and run the commands below, using your APK's file name. Accept the debugging prompt when it appears.

```sh
sudo apt update
sudo apt install -y adb
adb connect arc
adb install -r ThumbCtrl.apk
```

To update, copy the new APK and run the last command again. Your settings are kept, provided both APKs were signed with the same key.

A Chromebook managed by a school or employer may not allow any of this.

### Permissions

- **Bluetooth** is needed to connect to the BC2. Android 11 and older also ask for Location, which those versions require for Bluetooth scanning.
- **Accessibility** is needed for left, right, up, down, select, back, home and recents. The directional actions and select need Android 13 or newer. Thumb Ctrl doesn't ask to read what's on your screen. If Android blocks the setting, open the app's **App info** page and choose **⋮ → Allow restricted settings**.

Media controls work without Accessibility.

### Check that it can control your streaming app

You can do this without a BC2. Play something, then open **Diagnostics** in Thumb Ctrl, choose **Send Right** and return to your streaming app within five seconds. It should skip forward.

### Things to know

- Left and right go to the app on screen. How far they skip depends on the app.
- Play/pause goes to whichever app Android considers the current media player, which may not be the one on screen. On my Chromebook, it once resumed a music app instead of the show I had paused.
- Previous and next change tracks. They don't skip forward and back within a show.
- Volume actions change the media volume, but have no effect on Chromebooks where ChromeOS controls the volume.
- Android shows a notification while Thumb Ctrl runs in the background. Open the app again after restarting your device.

## macOS and Windows apps

- Keep Thumb Ctrl running while you use it. You can minimize it, but closing its window quits the app and disconnects the BC2.
- Keyboard shortcuts go to the active window. They assume a US keyboard layout.
- Media controls act like the media keys on your keyboard. The system chooses which player responds, usually the one that played most recently, even if its window isn't active. This includes players in a browser, if the browser and site support media keys. To skip forward or back within a show, use the site's keyboard shortcuts instead, with the browser as the active window.
- **macOS:** if your Mac blocks a development build the first time you open it, go to **System Settings → Privacy & Security** and choose **Open Anyway**.
- **macOS:** enable Thumb Ctrl under **Privacy & Security → Accessibility**. Newer versions of macOS may call this **Device Control and Data Access**.
- **Windows:** shortcuts can't be sent to an app running as administrator unless Thumb Ctrl is too.

## Sync profiles between Chrome and Android

If you use both versions on the same Chromebook, you can copy profiles between them. This is optional, and neither version needs the other to work.

1. In the Android app, open **Settings** and turn on **Chrome profile sync**. This setting only appears on Chromebooks.
2. If you want the extension to use the BC2, turn off **Auto-connect controllers**.
3. Choose **Pair with Chrome** to see an eight-digit code.
4. In the extension's settings, open **Android sync** and enter the code within two minutes.
5. Choose a direction for each profile and click **Apply chosen**, or click **Sync all** to copy changes both ways.

You'll be asked what to do if a profile changed in both places, and before anything is deleted. Mappings that the other version doesn't support have to be changed first, or you can leave that profile unchanged and use **Apply chosen** for the rest. Timing settings are only copied if you select **Also sync timing settings**. If you have two controllers, check that they're in the same order in both places.

Sync uses ChromeOS's internal connection between Chrome and Android. It doesn't use the internet or your Wi-Fi network. Access requires pairing, but the connection isn't encrypted. Turn off **Chrome profile sync** to stop it, or choose **Revoke access** to remove the pairing.

If the extension can't find the Android app, open the app and try again. If it still can't, share the profiles as `.thumbctrl` files.

## Troubleshooting

**Thumb Ctrl can't find the BC2.** Tap a button to wake it. If it's awake, something else is probably connected to it. To free it from Thumb Ctrl on another device:

- **Chrome extension:** click **Disconnect**.
- **Android app:** turn off **Auto-connect controllers** in Settings. Closing the app isn't enough, because it stays connected in the background.
- **macOS and Windows apps:** quit Thumb Ctrl.

For any other app, disconnect it there or turn off Bluetooth on that device.

**The BC2 is connected, but nothing happens.** Make sure the app you want to control is the active window. Use test mode to check that button presses are arriving, then check the permissions for your version above.

**It works in Netflix on my Chromebook, but not in YouTube TV.** YouTube TV is a web app there, so you need the [Chrome extension](../README.md#on-a-chromebook-check-what-kind-of-app-you-have).

**The extension does nothing on a particular site.** Click on the page so that it's the active window, then try again. If that doesn't help, open **Diagnostics** in the extension's settings, where **Recent events** shows what happened to each press. Some sites use players that the extension can't find. For those, try assigning the site's own [keyboard shortcuts](#keyboard-shortcuts). If that doesn't work either, please [open an issue](https://github.com/mmindenhall/thumb-ctrl/issues). On a Mac or PC, you can use the desktop app with the site's keyboard shortcuts instead.

**On a Mac, Accessibility is on but Thumb Ctrl still asks for it.** This can happen after an update to a development build. Remove Thumb Ctrl from the list, add it again and turn it on.

**Single taps feel slow.** Remove the double-click and both-buttons actions. With **Long press**, a tap is sent when you release the button, not when you press it.
