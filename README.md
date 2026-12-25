# Aula F75 Max Driver

<p align="center">
  <img src="assets/app-icon.png" width="128" alt="Aula F75 Max Driver app icon">
</p>

Configure your Epomaker x Aula F75 Max keyboard on macOS, Linux, and Android.

**[Download the latest version](https://github.com/VitalyArt/Aula-F75-Max-Driver/releases/latest)**

## What you can do

- Customize RGB lighting, assign colors to individual keys, preview effects, and save profiles.
- Crop a photo to the display or upload an animated GIF.
- Sync the keyboard clock with your device's local time.
- Remap keys and assign recorded macros in the base and Fn layers of the standard ANSI F75 Max over USB-C.
- Run music- or CPU-reactive lighting on macOS and Linux.
- Check battery level and adjust performance, sleep, and Game Mode settings.
- Get low-battery notifications on macOS and Linux.
- See the keyboard’s battery level in the macOS Batteries widget when using the 2.4 GHz USB receiver while the driver is running. This uses private IOKit APIs and may be unavailable on some macOS versions.
- Open **Keyboard guide** for offline Fn shortcuts, pairing, and Windows/Mac function-key reference.

## Download and install

Open the [download page](https://github.com/VitalyArt/Aula-F75-Max-Driver/releases/latest) and choose the file for your device. You do not need developer tools to install the app.

| Platform | Requirements | Download |
| --- | --- | --- |
| macOS | macOS 14 or newer, Apple Silicon Mac | `.dmg` |
| Linux | Debian / Ubuntu, amd64 (Intel / AMD) or arm64 (ARM64) | `.deb` |
| Android | Android 9 or newer, USB OTG support | `.apk` |

### macOS

1. Open the downloaded DMG and drag **Aula F75 Max Driver** into **Applications**.
2. Open the app from Applications.
3. If macOS blocks it, dismiss the warning, open **System Settings → Privacy & Security**, and click **Open Anyway** for the app. Confirm to open it.

### Linux

Download the DEB matching your computer's architecture. Open a terminal in its download folder and run the following, keeping only the Aula DEB you want to install in that folder:

```sh
sudo apt update
sudo apt install ./AulaF75MaxDriver-v*_*.deb
```

Unplug and reconnect the keyboard and receiver after installation, then open **Aula F75 Max Driver** from your applications menu. Run the app normally, without `sudo`.

With the 2.4 GHz USB receiver, the app shares the keyboard battery level with UPower while running, including in the tray. Open your desktop’s power menu to look for **AULA F75 Max**. The reading refreshes every five minutes or when you check the battery in Aula. Switching to Bluetooth, unplugging the receiver, quitting the app, or losing the reading removes the entry.

The DEB includes an optional helper for systemd 253 or newer with logind, UHID and HID battery support. It accepts percentages from the active local user on seat0. The app does not need access to `/dev/uhid`. Desktop support varies. If the system indicator is unavailable, you can still check the battery in Aula.

The DEB also fixes F1–F12 being treated as media keys by setting `hid_apple fnmode=2` immediately when the module is loaded and saving it in `/etc/modprobe.d/aula-f75-max.conf` for future boots. Installation and upgrades refresh initramfs when `update-initramfs` is available. This system-wide setting affects all keyboards handled by `hid_apple`.

To disable the persistent fix, comment out `options hid_apple fnmode=2` in that file, run `sudo update-initramfs -u`, and reboot. DEB upgrades preserve your configuration edits, but apply `fnmode=2` to the current session again; reboot to restore your chosen boot setting. Purging the package removes its configuration and refreshes initramfs; it does not change the current session's `fnmode`.

### Android

1. Open the downloaded APK. If prompted, allow your browser or file manager to install apps, then complete installation.
2. Connect the keyboard or receiver using a USB OTG adapter.
3. Open the app, tap **Grant USB access**, and approve the system prompt.

## Connect your keyboard

Choose the connection for the task you want to perform:

| Connection | Keyboard mode | Available functions |
| --- | --- | --- |
| USB data cable | Wired / USB | Upload images and GIFs, sync the clock, remap keys, write macros, change RGB lighting, apply per-key RGB, run desktop reactive lighting, factory reset |
| 2.4G USB receiver | 2.4G wireless | Read battery level, change RGB lighting, apply per-key RGB, run desktop CPU Load lighting, remap keys and write macros, and configure performance, sleep, and Game Mode |
| Bluetooth | Bluetooth wireless | Show the battery level in the desktop tray when the operating system reports it |

On Android, connect either accessory through OTG and grant USB access. Open **Home** to check the connection status.

- **Overview:** check connections and battery, then use **Apply profile now** to send a saved lighting profile immediately. In **Lighting → Effects**, selecting a local profile only changes the preview. Use **Apply to Keyboard** to send it. Quick actions preserve a pending edit in the editor.
- **Desktop tray:** open Aula, check the battery, change brightness, switch saved lighting profiles, stop Reactive, or quit. On macOS the icon appears in the menu bar and the Dock icon follows the window. On Linux the icon appears on desktops with a StatusNotifier tray. Closing the window with a tray available keeps Aula and any running Reactive effect active.
- **Lighting:** choose a built-in effect or open **Per Key** to assign colors to selected keys. On macOS and Linux, **Reactive** runs while the app is open. In **Music**, preview any of the six effects on the virtual keyboard with a silent demo. Connect over USB-C to run the selected effect with system audio. **CPU Load** supports USB-C and the 2.4G receiver. Over 2.4G, it sends at most one new color per second. Linux music lighting uses the default audio output through PulseAudio or PipeWire with its PulseAudio service.
- **Screen:** choose a photo or GIF, crop the photo or select how the file fits the display, and upload it over USB. On desktop you can preview the animation; Android previews the first GIF frame.
- **Clock:** connect the keyboard by USB and use the clock sync action.
- **Keys:** open **Keys** in the desktop sidebar or the **Keys** tab on Android. Select a layer and a key, then choose an action. **Apply Layer** writes the whole selected layer from the local profile over USB-C or 2.4G and may replace assignments made in other apps.

## Screenshots

### macOS

![macOS lighting effects and keyboard preview](site/screenshots/redesign-lighting.png)

### Linux

![Linux screen image and GIF preview](site/screenshots/linux-screen.png)

### Android

<img src="site/screenshots/android-preview-home.png" width="320" alt="Home in the redesigned Android app">

## If something is not working

**Keyboard not detected?** Check the keyboard mode and use a USB data cable. Reconnect the keyboard or receiver, and try a direct USB port instead of a hub. On Linux, reconnect both accessories after installing the DEB.

**macOS detects the keyboard but commands fail?** Allow the app in **System Settings → Privacy & Security → Input Monitoring**, then restart it. This permission is separate from allowing the app's first launch.

**Android cannot access the keyboard?** Confirm your device supports USB OTG, tap **Grant USB access**, and approve the prompt.

**Battery is unavailable?** Switch the keyboard to 2.4G mode with its receiver connected, or pair the keyboard over Bluetooth and check Overview or the desktop tray. On macOS, allow Aula to access Bluetooth so it can receive battery updates from the keyboard.

**Image upload or clock sync fails?** Use a USB data cable with the keyboard in wired mode. For uploads, try a small still image first.

Still stuck? [Report a problem](https://github.com/VitalyArt/Aula-F75-Max-Driver/issues/new?template=bug_report.yml) with your operating system, app version, connection type, and the step that failed. On desktop, open **Help** for the keyboard guide, **Diagnostics** and **Activity Log**.

## For developers

See the [development guide](docs/DEVELOPMENT.md) for building, testing, architecture, and release instructions.

## License

See [LICENSE](LICENSE).
