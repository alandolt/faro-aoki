# Switch the Polygon400 adapter from the Acer "USB Ethernet/RNDIS Gadget" driver (oem96.inf, usb8023.sys)
# to Windows' own "USB RNDIS Adapter" (netrndis.inf, usb80236.sys, Rndis5to6Conversion=1).
# NOTE: the plain "USB RNDIS6 Adapter" receives but never sends with the Polygon's 2013 firmware.
# Windows hides its RNDIS drivers from Device Manager (ExcludeFromSelect), so this uses the SetupAPI
# with DI_FLAGSEX_ALLOWEXCLUDEDDRVS, the official way to install such a driver.
#
# Admin PowerShell (64-bit), Polygon PLUGGED IN, PolyLite CLOSED, do not open ncpa.cpl:
#   powershell -ExecutionPolicy Bypass -File polygon_switch_driver.ps1                 (list only)
#   powershell -ExecutionPolicy Bypass -File polygon_switch_driver.ps1 -Install        (switch to RNDIS6)
# Back to the Acer driver:
#   powershell -ExecutionPolicy Bypass -File polygon_switch_driver.ps1 -Install -Inf oem96.inf -Model Gadget
# (or Device Manager -> adapter -> Properties -> Driver -> Roll Back Driver)
param(
    [switch]$Install,
    [string]$Inf = 'netrndis.inf',             # file in C:\Windows\INF
    [string]$Model = '^(?!.*RNDIS6).*RNDIS'    # 'USB RNDIS Adapter' (compat mode for old RNDIS devices, works with the Polygon); names are translated
)
$ErrorActionPreference = 'Stop'
if ([IntPtr]::Size -ne 8) { throw 'Run this in 64-bit PowerShell.' }
$infPath = Join-Path $env:windir "INF\$Inf"
if (-not (Test-Path $infPath)) { throw "$infPath not found." }

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class RndisSwitch {
    [StructLayout(LayoutKind.Sequential)]
    public struct SP_DEVINFO_DATA { public int cbSize; public Guid ClassGuid; public int DevInst; public IntPtr Reserved; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct SP_DEVINSTALL_PARAMS {
        public int cbSize; public int Flags; public int FlagsEx; public IntPtr hwndParent;
        public IntPtr InstallMsgHandler; public IntPtr InstallMsgHandlerContext; public IntPtr FileQueue;
        public IntPtr ClassInstallReserved; public int Reserved;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string DriverPath;
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct SP_DRVINFO_DATA {
        public int cbSize; public int DriverType; public IntPtr Reserved;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string Description;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string MfgName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string ProviderName;
        public long DriverDate; public long DriverVersion;
    }
    [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern IntPtr SetupDiGetClassDevsW(ref Guid ClassGuid, string Enumerator, IntPtr hwnd, int Flags);
    [DllImport("setupapi.dll", SetLastError = true)]
    public static extern bool SetupDiEnumDeviceInfo(IntPtr set, int index, ref SP_DEVINFO_DATA data);
    [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool SetupDiGetDeviceInstanceIdW(IntPtr set, ref SP_DEVINFO_DATA data, System.Text.StringBuilder id, int size, out int req);
    [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool SetupDiGetDeviceInstallParamsW(IntPtr set, ref SP_DEVINFO_DATA data, ref SP_DEVINSTALL_PARAMS p);
    [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool SetupDiSetDeviceInstallParamsW(IntPtr set, ref SP_DEVINFO_DATA data, ref SP_DEVINSTALL_PARAMS p);
    [DllImport("setupapi.dll", SetLastError = true)]
    public static extern bool SetupDiBuildDriverInfoList(IntPtr set, ref SP_DEVINFO_DATA data, int type);
    [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool SetupDiEnumDriverInfoW(IntPtr set, ref SP_DEVINFO_DATA data, int type, int index, ref SP_DRVINFO_DATA drv);
    [DllImport("setupapi.dll", SetLastError = true)]
    public static extern bool SetupDiDestroyDeviceInfoList(IntPtr set);
    [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern IntPtr SetupDiGetClassDevsW(IntPtr ClassGuid, string Enumerator, IntPtr hwnd, int Flags);
    [DllImport("setupapi.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool SetupDiSetDeviceRegistryPropertyW(IntPtr set, ref SP_DEVINFO_DATA data, int prop, byte[] buf, int size);
    [DllImport("newdev.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern bool DiInstallDevice(IntPtr hwnd, IntPtr set, ref SP_DEVINFO_DATA data, ref SP_DRVINFO_DATA drv, int flags, out bool reboot);
}
'@

$GUID_NET = [Guid]'4d36e972-e325-11ce-bfc1-08002be10318'
$DIGCF_PRESENT = 0x2; $DIGCF_ALLCLASSES = 0x4; $SPDIT_CLASSDRIVER = 1; $SPDRP_CLASSGUID = 0x8
$DI_ENUMSINGLEINF = 0x10000; $DI_FLAGSEX_ALLOWEXCLUDEDDRVS = 0x800

# All classes: the Polygon may be a network adapter (Acer driver) or a COM port (usbser, after removing Acer)
$set = [RndisSwitch]::SetupDiGetClassDevsW([IntPtr]::Zero, 'USB', [IntPtr]::Zero, ($DIGCF_PRESENT -bor $DIGCF_ALLCLASSES))
if ($set -eq [IntPtr](-1)) { throw "SetupDiGetClassDevs failed: $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
try {
    # 1. Find the present Polygon network adapter
    $dev = New-Object RndisSwitch+SP_DEVINFO_DATA
    $dev.cbSize = [Runtime.InteropServices.Marshal]::SizeOf($dev)
    $found = $false
    for ($i = 0; [RndisSwitch]::SetupDiEnumDeviceInfo($set, $i, [ref]$dev); $i++) {
        $sb = New-Object Text.StringBuilder 512; $req = 0
        [void][RndisSwitch]::SetupDiGetDeviceInstanceIdW($set, [ref]$dev, $sb, 512, [ref]$req)
        if ($sb.ToString() -match 'VID_0525&PID_A4A2') { $found = $true; $id = $sb.ToString(); break }
    }
    if (-not $found) { throw 'Polygon (VID_0525&PID_A4A2) not present. Plug it in and wait until Windows shows it (COM port or network adapter).' }
    $cur = Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceID -eq $id }
    "Polygon adapter : $id"
    "Current driver  : $($cur.DeviceName)  [$($cur.InfName), $($cur.DriverProviderName), $($cur.DriverVersion)]"
    "Current class   : $($dev.ClassGuid)  $(if ($dev.ClassGuid -eq $GUID_NET) { '(Net)' } else { '(not Net, e.g. COM port)' })"
    if ($dev.ClassGuid -ne $GUID_NET) {
        if (-not $Install) { "List only: with -Install the device is first moved to the network class, then gets the RNDIS6 driver."; return }
        else {
            # Move the device to the network class so network drivers can be listed and installed
            $b = [Text.Encoding]::Unicode.GetBytes($GUID_NET.ToString('B') + [char]0)
            if (-not [RndisSwitch]::SetupDiSetDeviceRegistryPropertyW($set, [ref]$dev, $SPDRP_CLASSGUID, $b, $b.Length)) { throw "Setting network class failed: $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
            $dev.ClassGuid = $GUID_NET
            "Moved device to network class."
        }
    }

    # 2. Build the driver list from exactly one INF, including drivers hidden from selection
    $p = New-Object RndisSwitch+SP_DEVINSTALL_PARAMS
    $p.cbSize = [Runtime.InteropServices.Marshal]::SizeOf($p)
    if (-not [RndisSwitch]::SetupDiGetDeviceInstallParamsW($set, [ref]$dev, [ref]$p)) { throw "GetDeviceInstallParams failed: $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
    $p.Flags = $p.Flags -bor $DI_ENUMSINGLEINF
    $p.FlagsEx = $p.FlagsEx -bor $DI_FLAGSEX_ALLOWEXCLUDEDDRVS
    $p.DriverPath = $infPath
    if (-not [RndisSwitch]::SetupDiSetDeviceInstallParamsW($set, [ref]$dev, [ref]$p)) { throw "SetDeviceInstallParams failed: $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }
    if (-not [RndisSwitch]::SetupDiBuildDriverInfoList($set, [ref]$dev, $SPDIT_CLASSDRIVER)) { throw "BuildDriverInfoList failed: $([Runtime.InteropServices.Marshal]::GetLastWin32Error())" }

    $drv = New-Object RndisSwitch+SP_DRVINFO_DATA
    $drv.cbSize = [Runtime.InteropServices.Marshal]::SizeOf($drv)
    $pick = $null
    "Drivers in $Inf :"
    for ($j = 0; [RndisSwitch]::SetupDiEnumDriverInfoW($set, [ref]$dev, $SPDIT_CLASSDRIVER, $j, [ref]$drv); $j++) {
        "   [$j] $($drv.Description)   ($($drv.MfgName) / $($drv.ProviderName))"
        if ($drv.Description -match $Model -and -not $pick) { $pick = $drv }
    }
    if (-not $pick) { throw "No driver matching '$Model' in $Inf." }
    "Selected        : $($pick.Description)"

    if (-not $Install) { ""; "List only. Add -Install to switch the Polygon adapter to '$Model'."; return }

    # 3. Install
    ""; "Installing '$Model' from $Inf ... (if Windows freezes for more than 2 minutes, unplug the Polygon)"
    $reboot = $false
    if (-not [RndisSwitch]::DiInstallDevice([IntPtr]::Zero, $set, [ref]$dev, [ref]$pick, 0, [ref]$reboot)) {
        throw "DiInstallDevice failed: Win32 error $([Runtime.InteropServices.Marshal]::GetLastWin32Error())"
    }
    "Done. Reboot needed: $reboot"
    Start-Sleep -Seconds 5
    "New driver      : $((Get-PnpDeviceProperty -InstanceId $id -KeyName DEVPKEY_Device_DriverDesc).Data)  [$((Get-PnpDeviceProperty -InstanceId $id -KeyName DEVPKEY_Device_DriverInfPath).Data)]  (check in Device Manager -> Network adapters)"
    "Next: unplug the Polygon, run polygon_offline_config.ps1 -Apply (new adapter), plug in, test PolyLite."
}
finally { [void][RndisSwitch]::SetupDiDestroyDeviceInfoList($set) }
