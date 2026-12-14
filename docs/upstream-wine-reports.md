# Upstream Wine Bugzilla Report Drafts

Ready-to-submit, application-agnostic reports for two general Wine issues observed on modern Linux Wayland desktops (verified still present on Wine `master`). Neither report depends on any specific third-party application; both reproduce with standard Linux tools (`wl-copy`, BlueZ) and built-in Win32 clipboard/registry inspection.

---

## 1. Comment on Existing WineHQ Bug #37418 — `winex11.drv` does not synthesize `CF_DIB` / `CF_DIBV5` from `image/png` clipboard selections

- **Target**: https://bugs.winehq.org/show_bug.cgi?id=37418
- **Component**: `winex11.drv` (`dlls/winex11.drv/clipboard.c`)
- **Affected users**: All Wine/XWayland users on Wayland desktops (GNOME, KDE, Hyprland, Sway, Niri, etc.)

### Copy-pasteable Bugzilla Comment

```text
This issue has become much more impactful on modern Wayland desktops where Wine runs under XWayland (`winex11.drv`).

On Wayland, screenshot utilities (`grim`, `slurp`, `spectacle`, `gnome-screenshot`, `wl-copy -t image/png`) and many native Wayland applications offer copied images exclusively as `image/png` (without also offering `image/bmp` or `PIXMAP`).

In `dlls/winex11.drv/clipboard.c`:
- `image/bmp` is mapped to `CF_DIB` (`import_bmp`).
- `image/png` is mapped only to the registered `"PNG"` clipboard format, without synthesizing `CF_DIB` / `CF_DIBV5` (and `winex11.drv` does not decode PNG).

As a result, any Win32 application that checks `IsClipboardFormatAvailable(CF_DIB)` / `CF_BITMAP` / `CF_DIBV5` (a large portion of native Win32/MFC/GDI apps) sees no pasteable image when pasting a Wayland screenshot, even though `image/png` is present on the XWayland selection.

### Minimal Reproduction (Wayland + XWayland)
1. Put a PNG image on the Wayland clipboard with only `image/png` offered:
   `wl-copy --type image/png < sample.png`
2. Verify XWayland selection targets:
   `xclip -selection clipboard -t TARGETS -o` -> lists `image/png` (no `image/bmp`).
3. Inside any Wine 11 prefix under XWayland, query `IsClipboardFormatAvailable(CF_DIB)` or paste into a Win32 app expecting `CF_DIB` / `CF_BITMAP`.
4. Result: `CF_DIB` is unavailable (`0`), paste is disabled or ignored.
5. Workaround confirmation: re-offering the exact same image as `image/bmp` alongside `image/png` immediately makes `CF_DIB` available and paste succeeds.

### Suggested Direction
Synthesize `CF_DIB` (or `CF_DIBV5`) when importing `image/png` in the clipboard layer (or lazily on `WM_RENDERFORMAT` using Wine's existing `windowscodecs` / `libpng` decoding path, avoiding adding a direct external dependency to `winex11.drv` if architectural constraints prefer keeping decoding out of the Unix driver).
```

---

## 2. New WineHQ Bugzilla Report — `winebth.sys` causes unbounded `HKLM\System\CurrentControlSet\Enum\WINEBTH` growth in `system.reg` from ambient rotating-MAC BLE devices

- **Target**: https://bugs.winehq.org/enter_bug.cgi?product=Wine
- **Product / Component**: `Wine` / `winebth.sys` (or `plugplay` / `wineserver`)
- **Severity**: `normal`
- **Summary**: `winebth.sys: ambient rotating-MAC BLE devices cause unbounded HKLM\System\CurrentControlSet\Enum\WINEBTH growth and wineserver flush spikes`

### Copy-pasteable Bugzilla Description

```text
### Overview
On Linux hosts with Bluetooth enabled (`bluetoothd` / BlueZ running), `winebth.sys` listens to BlueZ `org.bluez.Device1` objects over D-Bus and creates Windows PnP child PDOs under:

  HKLM\System\CurrentControlSet\Enum\WINEBTH\...

In environments with nearby Bluetooth Low Energy (BLE) devices (phones, earbuds, wearables, beacons using Resolvable Private Addresses that rotate MAC addresses frequently), BlueZ transiently discovers hundreds or thousands of unpaired `org.bluez.Device1` objects and emits `PropertiesChanged` signals (e.g., RSSI updates).

`winebth.sys` persists PnP device registry keys for these transient, unpaired BLE devices without pruning stale/unpaired entries. Over time, `system.reg` grows unboundedly and frequent registry flushes cause noticeable `wineserver` CPU spikes and UI stalls across all applications sharing the prefix.

### Code Analysis (Wine master)
In `dlls/winebth.sys/` (`dbus.c`, `unixlib.c`, `winebth.c`):
- `org.bluez.Device1` objects observed via D-Bus ObjectManager / `InterfacesAdded` are registered as child PDOs without filtering out transient unpaired BLE devices (e.g. `Paired == false && Connected == false && Trusted == false`), and their `Enum\WINEBTH` registry entries accumulate permanently in `system.reg`.
- Ongoing `PropertiesChanged` updates for ambient devices trigger repeated registry mutations and `wineserver` hive saves.

### Minimal Reproduction
1. Ensure host `bluetoothd` is active in an area with nearby BLE devices (or run `bluetoothctl scan on` briefly).
2. Create a fresh Wine 11 prefix and keep any long-running Win32 application open (`wine notepad` or similar).
3. Periodically inspect `system.reg`:
   `grep -c 'Enum\\\\WINEBTH' "$WINEPREFIX/system.reg"`
   `stat -c '%s %n' "$WINEPREFIX/system.reg"`
4. Observed: `Enum\WINEBTH` entries grow continuously as ambient BLE MAC addresses rotate; `system.reg` grows by megabytes and `wineserver` periodically spikes CPU while rewriting the registry file.
5. Control: setting `WINEDLLOVERRIDES="winebth.sys=d"` (or disabling the `winebth` service) completely stops `Enum\WINEBTH` growth and eliminates the periodic `wineserver` flush spikes.

### Expected Behavior
- Transient, unpaired/unconnected ambient BLE devices discovered by BlueZ should either not create persistent `Enum\WINEBTH` registry entries (use volatile/in-memory state or only persist paired/trusted/connected devices), and/or
- Removed/expired transient devices should be pruned from `Enum\WINEBTH` so `system.reg` does not grow without bound.
```
