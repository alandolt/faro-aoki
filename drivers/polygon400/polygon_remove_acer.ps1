# Plan B, step 1: remove the Acer "USB Ethernet/RNDIS Gadget" driver so the Polygon comes up as a
# harmless COM port (usbser) on the next plug-in. Then polygon_switch_driver.ps1 -Install can put
# Windows' own RNDIS6 driver on it without the Acer driver hanging.
# Run WHILE THE POLYGON IS UNPLUGGED, admin PowerShell:
#   powershell -ExecutionPolicy Bypass -File polygon_remove_acer.ps1           (show only)
#   powershell -ExecutionPolicy Bypass -File polygon_remove_acer.ps1 -Apply    (do it)
#   powershell -ExecutionPolicy Bypass -File polygon_remove_acer.ps1 -RestoreDriverSearch
#        (undo the Windows Update driver-search block only)
param([switch]$Apply, [switch]$RestoreDriverSearch)
$ErrorActionPreference = 'Stop'
$dsKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\DriverSearching'

if ($RestoreDriverSearch) {
    Set-ItemProperty $dsKey SearchOrderConfig 1 -Type DWord
    'Windows Update driver search restored (SearchOrderConfig=1).'
    return
}

$devs = @(Get-PnpDevice | Where-Object InstanceId -match 'VID_0525&PID_A4A2')
if ($devs | Where-Object Status -eq 'OK') { throw 'The Polygon is plugged in. Unplug it first, then run again.' }

# Acer driver packages in the driver store (original name rndis.inf, provider Acer)
$pkgs = @()
$block = @()
foreach ($l in (pnputil /enum-drivers) + '') {
    if ($l -match '^\s*$') {
        $t = $block -join "`n"
        if ($t -match '(?i)acer' -and $t -match '(?i)rndis') {
            $m = [regex]::Match($t, '(oem\d+\.inf)')
            if ($m.Success) { $pkgs += $m.Groups[1].Value }
        }
        $block = @()
    } else { $block += $l }
}

"Windows Update driver search : SearchOrderConfig = $((Get-ItemProperty $dsKey -ErrorAction SilentlyContinue).SearchOrderConfig)  (0 = off)"
"Old Polygon device entries   : $($devs.Count)"
$devs | ForEach-Object { "   $($_.Class) $($_.FriendlyName)  $($_.InstanceId)" }
"Acer RNDIS driver packages   : $(if ($pkgs) { $pkgs -join ', ' } else { 'none' })"

if (-not $Apply) { ''; 'Nothing changed (show only). Add -Apply (Polygon unplugged).'; return }

''
# 1. Stop Windows Update from fetching a driver for the Polygon again
Set-ItemProperty $dsKey SearchOrderConfig 0 -Type DWord
'1. Windows Update driver search off (SearchOrderConfig=0). Undo later with -RestoreDriverSearch.'

# 2. Remove the old device entries (one per USB port), so the next plug-in starts fresh
foreach ($d in $devs) {
    $r = pnputil /remove-device "$($d.InstanceId)" 2>&1 | Out-String
    "2. removed $($d.InstanceId): $(($r -split "`n" | Where-Object { $_ -match '\S' } | Select-Object -Last 1).Trim())"
}

# 3. Delete the Acer driver package(s) from the driver store
foreach ($p in $pkgs) {
    $r = pnputil /delete-driver $p /uninstall /force 2>&1 | Out-String
    "3. deleted $p : $(($r -split "`n" | Where-Object { $_ -match '\S' } | Select-Object -Last 1).Trim())"
}
''
'Done. Now plug the Polygon in: it should appear as a COM port (Ports, usbser).'
'Then: powershell -ExecutionPolicy Bypass -File polygon_switch_driver.ps1 -Install'
