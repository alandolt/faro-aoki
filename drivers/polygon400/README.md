# Mightex Polygon400 (DMD)

The Mightex Polygon400 patterned illuminator (DSI model) connects to the PC over mini USB. Mightex no longer supports it. This folder explains how it connects, how to set it up on Windows 7 and Windows 11, and how to recover it. The scripts here were written and tested on the IX83 CSU setup in December 2026.

## How the device connects

There is no Mightex USB driver. A small Linux computer inside the Polygon (firmware from about 2013) presents itself to Windows as a USB network card. Windows shows it as "RNDIS/Ethernet Gadget", with USB ID `VID_0525&PID_A4A2`.

- **The Polygon assigns the PC's address.** It runs a DHCP server and gives the PC its own IP minus one.
- **Current setting: Polygon `192.168.213.100`, PC `192.168.213.99`.** The factory default was 192.168.1.100 and .99. That range clashes with many networks, so we changed it.
- **Keep the PC adapter on "Obtain an IP address automatically".** PolyLite finds the Polygon only through that DHCP lease: it looks for an adapter with "NDIS" in its name and connects to that adapter's DHCP server. With a static IP, PolyLite finds nothing, even in manual mode.
- PolyLite controls the device over TCP port 21845.
- To change the Polygon's IP, use PolyLite: Help → Device Information → Change Device IP Address, or use `polygon_rescue.ps1`.
  - The new IP must end in .3 to .254, because the PC gets IP minus 1. If the Polygon ends in .1, the PC would get .0, which is invalid, and nothing can connect.
  - The new IP takes effect after you switch the Polygon off and on.
- The device configuration files (`MT_Polygon400_SDK\DSI...\*.dcg, *.dgc`) stay next to `PolyLite.exe`, as before. The "Device Configuration Installer" only copies those files.

## Windows 7

Device Manager → the "RNDIS/Ethernet Gadget" device → Update driver → Browse my computer → Let me pick → Network adapters → Microsoft → Remote NDIS Compatible Device. This is also in the Mightex manual, section 3.2.2.

## Windows 10 and 11

**Do not use the driver that Windows Update installs.** Windows Update installs Acer's "USB Ethernet/RNDIS Gadget" driver (`rndis.inf`, from 2010). With that driver the Polygon still works, but Windows' network management freezes:

- The internet drops.
- `ncpa.cpl` and Explorer hang.
- Sometimes this happens already at startup.

Unplugging the Polygon releases the freeze. Changing the routing or the IP does not help.

**The fix is Windows' own RNDIS driver in compatibility mode:** "USB RNDIS Adapter" from `netrndis.inf`, with `Rndis5to6Conversion = 1`.

- The plain "USB RNDIS6 Adapter" does not work. It receives data from the Polygon but never sends any.
- Windows 11 hides its own RNDIS drivers from every driver selection dialog (`ExcludeFromSelect`), so you cannot pick them in Device Manager. `polygon_switch_driver.ps1` installs them through the SetupAPI instead.

Run all steps as administrator. Start with the Polygon unplugged.

1. Stop Windows Update from bringing the Acer driver back. Open `sysdm.cpl` → Hardware → Device Installation Settings → **No**.
2. Remove the Acer driver. Device Manager → View → Show hidden devices → Network adapters. For every "USB Ethernet/RNDIS Gadget": Uninstall device, and tick "Attempt to remove the driver for this device". You can also run `polygon_remove_acer.ps1 -Apply` instead.
3. Plug in the Polygon. It now appears as a COM port ("USB Serial Device"). This is expected.
4. Install the Microsoft driver: `powershell -ExecutionPolicy Bypass -File polygon_switch_driver.ps1 -Install`. Device Manager now shows "USB RNDIS Adapter" under Network adapters.
5. Unplug the Polygon and run `powershell -ExecutionPolicy Bypass -File polygon_offline_config.ps1 -Apply`.
6. Plug in the Polygon and wait 1 to 2 minutes. `ipconfig` should show `192.168.213.99`. Start PolyLite.

Windows creates a separate device entry for each USB port the Polygon is plugged into. **Use the same USB port every time.** On a new port the Polygon appears as a COM port again, so repeat steps 4 to 6.

To do step 5 by hand instead: open `regedit`, go to `HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}\00NN` (the subkey whose `DriverDesc` is the RNDIS adapter), and add these DWORD values:

- `Rndis5to6Conversion = 1`
- `*NdisDeviceType = 1`
- `PnPCapabilities = 24` (decimal)

## Scripts

| Script | Runs on | What it does |
|---|---|---|
| `polygon_switch_driver.ps1` | Win 10/11, 64-bit, admin, Polygon plugged in | Installs Windows' hidden "USB RNDIS Adapter" (compatibility mode), from the COM port state or from another network driver. Without `-Install` it only lists. To go back to Acer: `-Install -Inf oem96.inf -Model Gadget` (only if the Acer package is still installed). |
| `polygon_offline_config.ps1` | Win 10/11, admin, Polygon unplugged | Sets on every Polygon adapter (one per USB port): `*NdisDeviceType=1` (device link, not a network: no network profile, no internet route), `PnPCapabilities=24` (no power saving), NetBIOS off, `Rndis5to6Conversion=1` on the Microsoft driver, and DHCP on. Writes only the registry and makes a `.reg` backup. `-Undo` removes the settings. |
| `polygon_remove_acer.ps1` | Win 10/11, admin, Polygon unplugged | Turns off driver downloads from Windows Update, removes the old Polygon device entries, and deletes the Acer driver package. `-RestoreDriverSearch` turns Windows Update driver downloads back on. |
| `polygon_diag_full.ps1` | Win 10/11, admin | Full diagnosis. Start it with the Polygon unplugged and plug in when it asks. It records where the driver came from, all adapter settings, the DHCP lease, and the event logs, and it checks every few seconds what hangs. Each check has a time limit, so a frozen network stack cannot block the script. The report is saved next to the script. |
| `polygon_diag.ps1` | Win 10/11, admin | Short version of the diagnosis, as a one-time snapshot. |
| `polygon_rescue.ps1` | Win 7 and later (PowerShell 2.0, runs itself as 32-bit) | Connects to the Polygon at a known IP through Mightex's own `MT_Polygon400_SDK.dll`, without PolyLite's DHCP-based detection, and can change the IP. Use it when PolyLite cannot find the device. Copy it next to `PolyLite.exe` and give the PC adapter a static IP in the Polygon's network first. Then run `.\polygon_rescue.ps1 -DeviceIP <ip>` (test only) and add `-NewIP 192.168.213.100` to change the IP. |

## SDK notes

These were found by disassembling `MT_Polygon400_SDK.dll` (32-bit Delphi, cdecl exports):

- `MTPLG_InitDevice(int count, uint[] ips)` opens devices at the given IPs. With `-1` it uses DHCP-based detection instead. It returns the number of devices found, -1 for none, or -5 for an invalid IP.
- An IP is passed as a `uint` with the first octet in the lowest byte. The SDK rejects 127.x addresses, and host parts .0 and .255.
- `MTPLG_ConnectDev(dev)`: 0 means connected.
- `MTPLG_ChangeDevIPAddr(dev, uint ip)`: 0 means OK.
- `MTPLG_UnInitDevice()` closes the SDK.
- The SDK needs `MT_Polygon400_IMGC.dll` in the same folder.
