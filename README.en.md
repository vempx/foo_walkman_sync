# Walkman Sync

[简体中文](README.md)

Walkman Sync works with 32-bit and 64-bit foobar2000 for Windows. It sends tracks and playlists over USB to MTP devices and players in mass-storage mode. You can copy the original files or transcode them, and manage playlist subscriptions separately for each device.

## Install

Download the package that matches **your foobar2000 installation** from [Releases](https://github.com/vempx/foo_walkman_sync/releases/latest). Install it under **Preferences → Components**, then restart foobar2000.

- For 64-bit foobar2000, choose the file ending in `-x64.fb2k-component`.
- For 32-bit foobar2000, choose the file ending in `-x86.fb2k-component`.

To enable the foobox sidebar menu, run the following command in PowerShell from your foobar2000 profile folder, then reload the panel. For 32-bit foobar2000, replace `user-components-x64` with `user-components`.

```powershell
& '.\user-components-x64\foo_walkman_sync\foobox\install-foobox.ps1' -ProfilePath (Get-Location).Path
```

## Use

1. Connect your player and add it under **Preferences → Tools → Walkman Sync**. Select the internal storage, SD card, or drive, then set the music folder and file path pattern. Choose a language at the top of the page and click **Apply**.
2. To send tracks, select them and choose **Walkman Sync → Send to → device name** from the context menu.
3. To send playlists, select them in the foobox sidebar and choose **Walkman Sync → device name → Send**. The component transfers the tracks and creates M3U8 playlists with relative paths in the original track order.
4. To subscribe to playlists, choose **Subscribe** from the same menu. Click **Sync all subscriptions** to update them manually. To sync automatically when the device connects, check the playlists in the **Auto-sync** column and enable the device’s auto-sync checkbox.

Each device has its own encoding, DSP, and resampling settings. Place command-line encoders in the `encoders` folder next to the foobar2000 executable. Playlists on the same device can reuse tracks already transferred. Unsubscribing keeps the files on the device.

The logical CPU count sets the parallel transcoding limit. Tracks are written to each device one at a time.

## Development

From the workspace root alongside the foobar2000 SDK, run `./walkman/build.ps1` for x64 or `./walkman/build.ps1 -Architecture x86` for x86. The packages are written to `build/x64/` and `build/x86/` respectively.

[Project layout and tests (Chinese)](docs/layout.md) · [Code review (Chinese)](docs/review.md)
