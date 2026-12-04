# Polygon400 (RNDIS USB gadget) on Windows 10/11: stop Windows from treating its USB link as a network.
# Run WHILE THE POLYGON IS UNPLUGGED. Writes only the registry, never talks to the (hanging) driver.
# The IP setting stays automatic (DHCP): PolyLite finds the Polygon through the DHCP server.
# The Polygon has no USB serial number, so Windows makes one adapter per USB port it was
# plugged into ("Ethernet 3", "Ethernet 7", ...). This script handles all of them.
#
# Admin PowerShell:
#   powershell -ExecutionPolicy Bypass -File polygon_offline_config.ps1           (show only)
#   powershell -ExecutionPolicy Bypass -File polygon_offline_config.ps1 -Apply    (write)
#   powershell -ExecutionPolicy Bypass -File polygon_offline_config.ps1 -Undo     (remove the settings)
param(
    [switch]$Apply,
    [switch]$Undo
)
$ErrorActionPreference = 'Stop'
$netClassGuid = '{4d36e972-e325-11ce-bfc1-08002be10318}'
$netClass = "HKLM:\SYSTEM\CurrentControlSet\Control\Class\$netClassGuid"
$netConn  = "HKLM:\SYSTEM\CurrentControlSet\Control\Network\$netClassGuid"
$tcpip    = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
$netbt    = 'HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces'

# All network adapters Windows ever created for the Polygon (present or not)
$devs = @(Get-PnpDevice -Class Net -ErrorAction SilentlyContinue | Where-Object InstanceId -match 'VID_0525&PID_A4A2')
if ($devs.Count -eq 0) { throw "No network adapter with the Polygon USB ID (VID_0525&PID_A4A2) found. Plug the Polygon in once, then unplug and run again." }

if (($Apply -or $Undo) -and ($devs | Where-Object Status -eq 'OK')) {
    throw "A Polygon adapter is present. Unplug the Polygon first, then run again."
}

$bak = Join-Path $PSScriptRoot ("polygon_backup_{0:yyyyMMdd_HHmmss}.reg" -f (Get-Date))
$i = 0
foreach ($dev in $devs) {
    $i++
    $drv = (Get-PnpDeviceProperty -InstanceId $dev.InstanceId -KeyName DEVPKEY_Device_Driver).Data   # "{guid}\00NN"
    if (-not $drv) { "[$i] $($dev.InstanceId): no driver key, skipped"; continue }
    $drvKey = Join-Path $netClass ($drv.Split('\')[1])
    $guid = (Get-ItemProperty $drvKey).NetCfgInstanceId
    $conn = (Get-ItemProperty "$netConn\$guid\Connection" -ErrorAction SilentlyContinue).Name
    $tcpKey = "$tcpip\$guid"
    $nbKey  = "$netbt\Tcpip_$guid"

    if ($Apply) {
        reg export ($drvKey -replace '^HKLM:', 'HKLM') ($bak -replace '\.reg$', "_$i.reg") /y | Out-Null
        Set-ItemProperty $drvKey '*NdisDeviceType' 1 -Type DWord
        Set-ItemProperty $drvKey 'PnPCapabilities' 24 -Type DWord
        if ((Get-ItemProperty $drvKey).InfPath -eq 'netrndis.inf') { Set-ItemProperty $drvKey 'Rndis5to6Conversion' 1 -Type DWord }   # compat mode, needed by the Polygon
        if (-not (Test-Path $nbKey)) { New-Item $nbKey -Force | Out-Null }
        Set-ItemProperty $nbKey 'NetbiosOptions' 2 -Type DWord
        if ((Get-ItemProperty $tcpKey -ErrorAction SilentlyContinue).EnableDHCP -eq 0) {
            Set-ItemProperty $tcpKey EnableDHCP 1 -Type DWord        # PolyLite needs DHCP
            Set-ItemProperty $tcpKey IPAddress @('0.0.0.0') -Type MultiString
            Set-ItemProperty $tcpKey SubnetMask @('0.0.0.0') -Type MultiString
        }
    } elseif ($Undo) {
        Remove-ItemProperty $drvKey '*NdisDeviceType' -ErrorAction SilentlyContinue
        Remove-ItemProperty $drvKey 'PnPCapabilities' -ErrorAction SilentlyContinue
        if (Test-Path $nbKey) { Set-ItemProperty $nbKey 'NetbiosOptions' 0 -Type DWord }
    }

    $d = Get-ItemProperty $drvKey
    $t = Get-ItemProperty $tcpKey -ErrorAction SilentlyContinue
    $n = Get-ItemProperty $nbKey -ErrorAction SilentlyContinue
    ""
    "[$i] $conn  [$($dev.Status)]  $($dev.InstanceId)"
    "    Driver          : $($d.DriverDesc)  ($($d.InfPath), $($d.DriverVersion), $($d.ProviderName))"
    "    *NdisDeviceType : $($d.'*NdisDeviceType')   (1 = device link, not a network)"
    "    PnPCapabilities : $($d.PnPCapabilities)   (24 = no power saving)"
    "    Rndis5to6Conv.  : $($d.Rndis5to6Conversion)   (1 = compat mode; needed with Microsoft netrndis.inf)"
    "    NetbiosOptions  : $($n.NetbiosOptions)   (2 = NetBIOS off)"
    "    EnableDHCP      : $($t.EnableDHCP)   (must be 1 for PolyLite)"
    "    Last DHCP lease : IP $($t.DhcpIPAddress)  server $($t.DhcpServer)  mask $($t.DhcpSubnetMask)  gateway [$($t.DhcpDefaultGateway -join ',')]  DNS [$($t.DhcpNameServer)]"
}
""
if ($Apply) { "Written. Backups: $($bak -replace '\.reg$', '_N.reg'). Plug the Polygon in, wait 1-2 min, start PolyLite." }
elseif ($Undo) { 'Settings removed.' }
else { 'Nothing changed (show only). Unplug the Polygon and add -Apply to write.' }
