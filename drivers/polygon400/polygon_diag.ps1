# Polygon400 RNDIS diagnosis. Run in an admin PowerShell on the mic laptop:
#   powershell -ExecutionPolicy Bypass -File polygon_diag.ps1
# Each check runs with a time limit, so a hanging network stack cannot block the script.
# Output: polygon_diag_<time>.txt on the Desktop.

$out = Join-Path ([Environment]::GetFolderPath('Desktop')) ("polygon_diag_{0:yyyyMMdd_HHmmss}.txt" -f (Get-Date))
function W($s) { $s | Out-File -FilePath $out -Append -Width 300 -Encoding utf8 }
function Run($title, [scriptblock]$sb, $timeout = 20) {
    W "`n===== $title"
    $j = Start-Job -ScriptBlock $sb
    if (Wait-Job $j -Timeout $timeout) { W (Receive-Job $j 2>&1 | Out-String -Width 300) }
    else { W "!!! TIMEOUT after $timeout s (this call hangs)"; Stop-Job $j }
    Remove-Job $j -Force
}

W "Polygon diag $(Get-Date -Format o) on $env:COMPUTERNAME"
Run 'Windows version' { Get-ComputerInfo -Property OsName, OsVersion, OsBuildNumber | Format-List }

# Polygon USB device and its driver (works also when unplugged)
Run 'PnP devices VID_0525 (Polygon)' {
    Get-PnpDevice | Where-Object InstanceId -match 'VID_0525' | ForEach-Object {
        $_ | Format-List Status, Class, FriendlyName, InstanceId
        Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName DEVPKEY_Device_DriverInfPath, DEVPKEY_Device_DriverVersion, DEVPKEY_Device_DriverDate, DEVPKEY_Device_DriverProvider, DEVPKEY_Device_Service, DEVPKEY_Device_LastArrivalDate, DEVPKEY_Device_LastRemovalDate, DEVPKEY_Device_ProblemCode -ErrorAction SilentlyContinue | Format-Table KeyName, Data -AutoSize
    }
}
Run 'All network devices incl. unplugged' { Get-PnpDevice -Class Net | Format-Table Status, FriendlyName, InstanceId -AutoSize }

# These are the calls that may hang while the Polygon is plugged in
Run 'Get-NetAdapter' { Get-NetAdapter -IncludeHidden | Format-Table Name, InterfaceDescription, Status, MediaConnectionState, LinkSpeed, InterfaceGuid -AutoSize }
Run 'ipconfig /all' { ipconfig /all }
Run 'route print -4' { route print -4 }
Run 'IP interfaces (metric, DHCP)' { Get-NetIPInterface -AddressFamily IPv4 | Format-Table InterfaceAlias, InterfaceMetric, Dhcp, ConnectionState -AutoSize }
Run 'Connection profiles' { Get-NetConnectionProfile | Format-Table InterfaceAlias, Name, NetworkCategory, IPv4Connectivity -AutoSize }
Run 'RNDIS adapter advanced properties' { Get-NetAdapter | Where-Object InterfaceDescription -match 'NDIS|RNDIS|Gadget' | ForEach-Object { Get-NetAdapterAdvancedProperty -Name $_.Name | Format-Table DisplayName, DisplayValue, RegistryKeyword -AutoSize; Get-NetAdapterPowerManagement -Name $_.Name | Format-List } }
Run 'RNDIS adapter bindings' { Get-NetAdapter | Where-Object InterfaceDescription -match 'NDIS|RNDIS|Gadget' | ForEach-Object { Get-NetAdapterBinding -Name $_.Name | Format-Table Name, DisplayName, ComponentID, Enabled -AutoSize } }

# Stored TCP/IP settings per adapter (registry, never hangs)
Run 'Tcpip interface registry' {
    Get-ChildItem HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces | ForEach-Object {
        $p = Get-ItemProperty $_.PSPath
        "{0} DHCP={1} IP={2} Mask={3} GW={4} DhcpIP={5} DhcpGW={6} DhcpDNS={7}" -f $_.PSChildName, $p.EnableDHCP, ($p.IPAddress -join ','), ($p.SubnetMask -join ','), ($p.DefaultGateway -join ','), $p.DhcpIPAddress, ($p.DhcpDefaultGateway -join ','), $p.DhcpNameServer
    }
}

# Service state of the network stack
Run 'Network services' { Get-Service netman, NlaSvc, netprofm, Dhcp, Dnscache, NetSetupSvc, LanmanWorkstation -ErrorAction SilentlyContinue | Format-Table Name, Status -AutoSize }

# Events of the last 3 hours (driver, PnP, DHCP, network profile)
Run 'System events (3 h)' {
    Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = (Get-Date).AddHours(-3) } -ErrorAction SilentlyContinue |
        Where-Object { $_.ProviderName -match 'NDIS|Kernel-PnP|Tcpip|Dhcp|NetworkProfile|rndis|usbser|UserPnp|netsetup|Resource-Exhaustion' } |
        Select-Object -First 150 | Format-Table TimeCreated, ProviderName, Id, LevelDisplayName, Message -Wrap
} 40

# Driver install history for the Polygon
Run 'setupapi.dev.log (Polygon sections)' {
    $l = Get-Content C:\Windows\INF\setupapi.dev.log -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt $l.Count; $i++) { if ($l[$i] -match 'VID_0525') { $l[[Math]::Max(0, $i - 2)..[Math]::Min($l.Count - 1, $i + 25)]; '-----' } }
} 40

W "`n===== done $(Get-Date -Format o)"
Write-Host "Saved to $out"
