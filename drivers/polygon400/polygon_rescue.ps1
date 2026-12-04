# Polygon400 rescue: talk to the Polygon at a known IP through Mightex's own SDK DLL,
# without PolyLite's DHCP-based detection, and optionally change its IP address.
# Works on Windows 7 (PowerShell 2.0, .NET 3.5). Runs itself as 32-bit (the SDK DLL is 32-bit).
#
# Before: give the PC's Polygon adapter a fixed IP in the Polygon's network,
#         e.g. 192.168.213.2 / 255.255.255.0, no gateway. Close PolyLite.
#
# Test only:
#   powershell -ExecutionPolicy Bypass -File polygon_rescue.ps1 -AppDir C:\DMD\Application
# Change the Polygon's IP:
#   powershell -ExecutionPolicy Bypass -File polygon_rescue.ps1 -AppDir C:\DMD\Application -NewIP 192.168.213.100
param(
    [string]$AppDir = 'C:\DMD\Application',   # folder with MT_Polygon400_SDK.dll (and PolyLite.exe)
    [string]$DeviceIP = '192.168.213.1',      # current IP of the Polygon
    [string]$NewIP = ''                       # set to change the IP, e.g. 192.168.213.100
)

# Clean parameters first: cmd turns  "C:\folder\"  into  C:\folder"  (stray quote), which would break the relaunch
$AppDir   = $AppDir.Trim().Trim('"').Trim().TrimEnd('\')
$DeviceIP = $DeviceIP.Trim().Trim('"').Trim()
$NewIP    = $NewIP.Trim().Trim('"').Trim()

# Relaunch as 32-bit PowerShell if needed
if ([IntPtr]::Size -ne 4) {
    $ps32 = Join-Path $env:WINDIR 'SysWOW64\WindowsPowerShell\v1.0\powershell.exe'
    Write-Host "Restarting as 32-bit PowerShell..."
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $MyInvocation.MyCommand.Path, '-AppDir', $AppDir, '-DeviceIP', $DeviceIP)
    if ($NewIP) { $a += @('-NewIP', $NewIP) }
    & $ps32 $a
    exit $LASTEXITCODE
}

function Test-Ip([string]$s) {
    $p = $s.Split('.')
    if ($p.Count -ne 4) { return $false }
    foreach ($x in $p) { $n = 0; if (-not [int]::TryParse($x, [ref]$n) -or $n -lt 0 -or $n -gt 255) { return $false } }
    return $true
}
if (-not (Test-Ip $DeviceIP)) { Write-Host "DeviceIP '$DeviceIP' is not a valid IPv4 address."; exit 1 }
if ($NewIP) {
    if (-not (Test-Ip $NewIP)) { Write-Host "NewIP '$NewIP' is not a valid IPv4 address."; exit 1 }
    # The Polygon gives the PC (its own IP - 1). Both must be normal host addresses (.1 to .254).
    $lastNew = [int]($NewIP.Split('.')[3])
    if ($lastNew -lt 3 -or $lastNew -gt 254) {
        Write-Host "NewIP must end in .3 to .254 (the PC gets NewIP - 1). Recommended: 192.168.213.100"; exit 1
    }
    if ($NewIP -eq $DeviceIP) { Write-Host "NewIP equals DeviceIP, nothing to change."; exit 1 }
}

function IpToUInt([string]$s) {
    # SDK format: first octet in the lowest byte (same as in-memory network order)
    $b = ([Net.IPAddress]::Parse($s)).GetAddressBytes()
    return [BitConverter]::ToUInt32($b, 0)
}

Write-Host "== 1. Network check: TCP $DeviceIP port 21845 (Polygon control port)"
$c = New-Object Net.Sockets.TcpClient
$ar = $c.BeginConnect($DeviceIP, 21845, $null, $null)
$ok = $ar.AsyncWaitHandle.WaitOne(3000, $false) -and $c.Connected
$c.Close()
if (-not $ok) {
    Write-Host "   NO ANSWER on port 21845."
    Write-Host "   -> Check: does 'ping $DeviceIP' answer? Is the PC adapter in the same network (e.g. 192.168.213.2/24)?"
    Write-Host "   -> If ping answers but this port does not, the Polygon's control software is not running."
    exit 1
}
Write-Host "   OK, the Polygon's control software answers."
Start-Sleep -Seconds 1   # let the Polygon close the test connection before the SDK connects

# Find the SDK DLL: given folder (cleaned of stray quotes and trailing backslash), then the script's own folder
$AppDir = $AppDir.Trim().Trim('"').TrimEnd('\')
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$dll = $null
foreach ($d in @($AppDir, $here)) {
    $p = Join-Path $d 'MT_Polygon400_SDK.dll'
    Write-Host "   looking for: [$p] exists=$([IO.File]::Exists($p))"
    if ([IO.File]::Exists($p)) { $dll = $p; $AppDir = $d; break }
}
if (-not $dll) {
    Write-Host "MT_Polygon400_SDK.dll not found. Files in [$AppDir] that look related:"
    Get-ChildItem -LiteralPath $AppDir -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'polygon|polylite' } | ForEach-Object { Write-Host "   [$($_.Name)]  $($_.Length) bytes" }
    Write-Host "Tip: copy this script into the folder that holds PolyLite.exe and run it there without -AppDir."
    exit 1
}
Write-Host "   using SDK: $dll"
$imgc = Join-Path $AppDir 'MT_Polygon400_IMGC.dll'
if (-not [IO.File]::Exists($imgc)) {
    Write-Host "MT_Polygon400_IMGC.dll is missing in [$AppDir]. The SDK needs it; use the folder where PolyLite.exe runs from."
    exit 1
}
# Let Windows find the SDK's companion DLL (current directory and PATH)
[Environment]::CurrentDirectory = $AppDir
Set-Location -LiteralPath $AppDir
$env:PATH = "$AppDir;$env:PATH"

$src = @"
using System;
using System.Runtime.InteropServices;
public static class MTPLG {
    const string D = @"$dll";
    [DllImport(D, CallingConvention = CallingConvention.Cdecl)] public static extern int MTPLG_InitDevice(int count, uint[] ips);
    [DllImport(D, CallingConvention = CallingConvention.Cdecl)] public static extern int MTPLG_ConnectDev(int dev);
    [DllImport(D, CallingConvention = CallingConvention.Cdecl)] public static extern int MTPLG_DisconnectDev(int dev);
    [DllImport(D, CallingConvention = CallingConvention.Cdecl)] public static extern int MTPLG_ChangeDevIPAddr(int dev, uint ip);
    [DllImport(D, CallingConvention = CallingConvention.Cdecl)] public static extern int MTPLG_UnInitDevice();
}
"@
Add-Type -TypeDefinition $src

Write-Host "== 2. SDK: open Polygon at $DeviceIP (can take up to ~30 s)"
try {
    $r = [MTPLG]::MTPLG_InitDevice(1, [uint32[]]@(IpToUInt $DeviceIP))
} catch {
    Write-Host "   Could not load or call the SDK: $($_.Exception.Message)"
    Write-Host "   Nothing was changed on the Polygon."
    exit 1
}
Write-Host "   MTPLG_InitDevice -> $r   (1 = one device found; negative = error)"
if ($r -lt 1) { [void][MTPLG]::MTPLG_UnInitDevice(); exit 1 }

$r = [MTPLG]::MTPLG_ConnectDev(1)
Write-Host "   MTPLG_ConnectDev -> $r   (0 = connected)"
if ($r -ne 0) { [void][MTPLG]::MTPLG_UnInitDevice(); exit 1 }

if ($NewIP) {
    Write-Host "== 3. Change Polygon IP $DeviceIP -> $NewIP"
    $r = [MTPLG]::MTPLG_ChangeDevIPAddr(1, (IpToUInt $NewIP))
    Write-Host "   MTPLG_ChangeDevIPAddr -> $r   (0 = OK)"
    if ($r -eq 0) {
        $last = [int]($NewIP.Split('.')[3]) - 1
        $pc = ($NewIP.Split('.')[0..2] -join '.') + ".$last"
        Write-Host ""
        Write-Host "   Done. Now: 1) switch the Polygon off and on,"
        Write-Host "              2) set the PC adapter back to 'Obtain an IP address automatically',"
        Write-Host "              3) after 1-2 min 'ipconfig' should show $pc, then start PolyLite."
    }
} else {
    Write-Host "== Connection works. Run again with -NewIP 192.168.213.100 to change the address."
}
[void][MTPLG]::MTPLG_DisconnectDev(1)
[void][MTPLG]::MTPLG_UnInitDevice()
