# Polygon400 full diagnosis for the Windows 10/11 freeze (ncpa.cpl / Explorer / internet).
# Run in an ADMIN PowerShell. Start it with the Polygon UNPLUGGED; the script tells you when to plug in.
#   powershell -ExecutionPolicy Bypass -File polygon_diag_full.ps1
#   powershell -ExecutionPolicy Bypass -File polygon_diag_full.ps1 -Minutes 10     (longer monitoring)
# Every check runs in a separate runspace with a time limit; a hanging network stack cannot block it.
# Output: polygon_diag_full_<time>.txt next to this script (e.g. on the USB stick).
param(
    [double]$Minutes = 6,                 # monitoring duration after plugging in
    [string]$PolygonIP = '192.168.213.100',
    [switch]$NoPrompt                     # do not wait for Enter (for testing)
)

$here = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$out = Join-Path $here ("polygon_diag_full_{0:yyyyMMdd_HHmmss}.txt" -f (Get-Date))
$t0 = Get-Date
function W([string]$s) { Add-Content -LiteralPath $out -Value $s -Encoding UTF8 }
function Ts { '{0:HH:mm:ss}' -f (Get-Date) }

# Run a script block with a time limit. On timeout the runspace is abandoned (stopping it could hang too).
$script:abandoned = 0
function Invoke-Limited([scriptblock]$sb, [int]$sec = 20) {
    $ps = [powershell]::Create()
    [void]$ps.AddScript($sb.ToString())
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $h = $ps.BeginInvoke()
    if ($h.AsyncWaitHandle.WaitOne($sec * 1000)) {
        try { $r = $ps.EndInvoke($h) | Out-String -Width 300 } catch { $r = "ERROR: $($_.Exception.Message)" }
        $err = ($ps.Streams.Error | ForEach-Object { "ERR: $_" }) -join "`n"
        $ps.Dispose()
        return [pscustomobject]@{ Ok = $true; Ms = $sw.ElapsedMilliseconds; Text = ($r + $err) }
    }
    $script:abandoned++
    return [pscustomobject]@{ Ok = $false; Ms = $sw.ElapsedMilliseconds; Text = "!!! TIMEOUT after $sec s (this call hangs)" }
}
function Section([string]$title, [scriptblock]$sb, [int]$sec = 20) {
    Write-Host "  $title"
    W ""; W "===== $title   [$(Ts)]"
    $r = Invoke-Limited $sb $sec
    W $r.Text.TrimEnd()
    if (-not $r.Ok) { Write-Host "    -> TIMEOUT" -ForegroundColor Yellow }
}

function Snapshot([string]$label) {
    Write-Host "== Snapshot: $label"
    W ""; W "#####################################################################"
    W "##### SNAPSHOT: $label   [$(Ts)]"
    W "#####################################################################"
    Section 'Polygon PnP devices (all USB ports, present or not)' {
        Get-PnpDevice | Where-Object InstanceId -match 'VID_0525' | Format-Table Status, Class, FriendlyName, InstanceId -AutoSize
    }
    Section 'Polygon driver details (who provides it)' {
        Get-CimInstance Win32_PnPSignedDriver | Where-Object DeviceID -match 'VID_0525' |
            Format-List DeviceName, DeviceID, InfName, DriverProviderName, Manufacturer, DriverVersion, DriverDate, IsSigned, Signer
    } 60
    Section 'Polygon device properties' {
        Get-PnpDevice | Where-Object InstanceId -match 'VID_0525' | ForEach-Object {
            "--- $($_.InstanceId)"
            Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName DEVPKEY_Device_DriverInfPath, DEVPKEY_Device_DriverProvider, DEVPKEY_Device_DriverVersion, DEVPKEY_Device_DriverDate, DEVPKEY_Device_Service, DEVPKEY_Device_Driver, DEVPKEY_Device_BusReportedDeviceDesc, DEVPKEY_Device_CompatibleIds, DEVPKEY_Device_HardwareIds, DEVPKEY_Device_FirstInstallDate, DEVPKEY_Device_LastArrivalDate, DEVPKEY_Device_LastRemovalDate, DEVPKEY_Device_ProblemCode, DEVPKEY_Device_LocationInfo -ErrorAction SilentlyContinue |
                Format-Table KeyName, Data -AutoSize -Wrap
        }
    } 40
    Section 'Polygon adapter registry (all instances: settings + last DHCP lease)' {
        $cls = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
        $con = 'HKLM:\SYSTEM\CurrentControlSet\Control\Network\{4d36e972-e325-11ce-bfc1-08002be10318}'
        Get-PnpDevice -Class Net | Where-Object InstanceId -match 'VID_0525' | ForEach-Object {
            $drv = (Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName DEVPKEY_Device_Driver).Data
            $k = Join-Path $cls ($drv.Split('\')[1]); $d = Get-ItemProperty $k; $g = $d.NetCfgInstanceId
            $t = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$g" -ErrorAction SilentlyContinue
            $n = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\NetBT\Parameters\Interfaces\Tcpip_$g" -ErrorAction SilentlyContinue
            "--- $((Get-ItemProperty "$con\$g\Connection" -ErrorAction SilentlyContinue).Name)  [$($_.Status)]  $g  key $k"
            "  DriverDesc=$($d.DriverDesc) Inf=$($d.InfPath) Section=$($d.InfSection) Provider=$($d.ProviderName) Ver=$($d.DriverVersion) Date=$($d.DriverDate)"
            "  *NdisDeviceType=$($d.'*NdisDeviceType') PnPCapabilities=$($d.PnPCapabilities) *SelectiveSuspend=$($d.'*SelectiveSuspend') NetworkAddress=$($d.NetworkAddress)"
            "  NetbiosOptions=$($n.NetbiosOptions) EnableDHCP=$($t.EnableDHCP) StaticIP=$($t.IPAddress -join ',')"
            "  Lease: IP=$($t.DhcpIPAddress) Mask=$($t.DhcpSubnetMask) Server=$($t.DhcpServer) GW=[$($t.DhcpDefaultGateway -join ',')] DNS=[$($t.DhcpNameServer)] Domain=[$($t.DhcpDomain)] Obtained=$($t.LeaseObtainedTime)"
            "  All driver key values:"; $d.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' } | ForEach-Object { "    $($_.Name) = $($_.Value)" }
        }
    } 30
    Section 'Get-NetAdapter' { Get-NetAdapter -IncludeHidden | Format-Table Name, InterfaceDescription, Status, MediaConnectionState, LinkSpeed, MacAddress, ifIndex -AutoSize }
    Section 'ipconfig /all' { ipconfig /all }
    Section 'route print -4' { route print -4 }
    Section 'IP interfaces (metric, DHCP)' { Get-NetIPInterface -AddressFamily IPv4 | Format-Table ifIndex, InterfaceAlias, InterfaceMetric, Dhcp, ConnectionState, NlMtu -AutoSize }
    Section 'Connection profiles' { Get-NetConnectionProfile | Format-Table InterfaceAlias, Name, NetworkCategory, IPv4Connectivity, IPv6Connectivity -AutoSize }
    Section 'DNS servers per interface' { Get-DnsClientServerAddress -AddressFamily IPv4 | Format-Table InterfaceAlias, ServerAddresses -AutoSize }
    Section 'Polygon adapter: advanced properties, power management, bindings' {
        Get-NetAdapter -IncludeHidden | Where-Object { $_.PnPDeviceID -match 'VID_0525' } | ForEach-Object {
            "--- $($_.Name)"
            Get-NetAdapterAdvancedProperty -Name $_.Name -AllProperties -ErrorAction SilentlyContinue | Format-Table DisplayName, DisplayValue, RegistryKeyword, RegistryValue -AutoSize
            Get-NetAdapterPowerManagement -Name $_.Name -ErrorAction SilentlyContinue | Format-List
            Get-NetAdapterBinding -Name $_.Name -ErrorAction SilentlyContinue | Format-Table DisplayName, ComponentID, Enabled -AutoSize
        }
    } 30
    Section 'ARP / neighbours on the Polygon link' { arp -a }
    Section 'Network services' { Get-Service netman, NlaSvc, netprofm, Dhcp, Dnscache, NetSetupSvc, LanmanWorkstation, LanmanServer, FDResPub, fdPHost, SSDPSRV, lmhosts, iphlpsvc, WlanSvc, mpssvc -ErrorAction SilentlyContinue | Format-Table Name, Status, StartType -AutoSize }
    Section 'Processes: PolyLite, explorer, network related' {
        Get-Process | Where-Object { $_.Name -match 'PolyLite|explorer|svchost|dllhost|rundll32|mmc|SystemSettings' } | Sort-Object CPU -Descending | Select-Object -First 25 |
            Format-Table Name, Id, CPU, Handles, @{n = 'Threads'; e = { $_.Threads.Count } }, Responding, @{n = 'WS_MB'; e = { [int]($_.WorkingSet64 / 1MB) } } -AutoSize
    }
}

# ---------------------------------------------------------------- start
W "Polygon400 full diagnosis  $(Get-Date -Format o)  on $env:COMPUTERNAME  user $env:USERNAME"
W "Admin: $(([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator))"
Write-Host "Output file: $out"

Section 'Windows version' { Get-CimInstance Win32_OperatingSystem | Format-List Caption, Version, BuildNumber, OSArchitecture, MUILanguages, LastBootUpTime }
Section 'Computer' { Get-CimInstance Win32_ComputerSystem | Format-List Manufacturer, Model; Get-CimInstance Win32_BIOS | Format-List SMBIOSBIOSVersion, ReleaseDate }
Section 'Driver packages in the driver store matching RNDIS / gadget / VID_0525' {
    $cur = $null; $block = @()
    foreach ($l in (pnputil /enum-drivers)) {
        if ($l -match '^\s*$') { if (($block -join ' ') -match '(?i)rndis|gadget|0525|usb80236|net8023') { $block; '' }; $block = @() } else { $block += $l }
    }
} 60
Section 'INF files of the Polygon driver (header + models)' {
    Get-CimInstance Win32_PnPSignedDriver | Where-Object DeviceID -match 'VID_0525' | Select-Object -ExpandProperty InfName -Unique | ForEach-Object {
        $p = Join-Path $env:windir "INF\$_"
        "--- $p"
        if (Test-Path $p) { Get-Content $p | Select-Object -First 80 }
    }
} 60
Section 'Windows Update driver install history (RNDIS / gadget)' {
    $s = New-Object -ComObject Microsoft.Update.Session
    $q = $s.CreateUpdateSearcher(); $n = $q.GetTotalHistoryCount()
    if ($n -gt 0) { $q.QueryHistory(0, $n) | Where-Object { $_.Title -match '(?i)rndis|gadget|ethernet|acer|linux' } | Format-Table Date, Title, ResultCode -AutoSize -Wrap }
} 60
Section 'setupapi.dev.log: Polygon install sections' {
    $f = Join-Path $env:windir 'INF\setupapi.dev.log'
    $l = Get-Content $f -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt $l.Count; $i++) { if ($l[$i] -match 'VID_0525' -and $l[$i] -match '>>>') { $l[$i..([Math]::Min($l.Count - 1, $i + 60))]; '-----' } }
} 60
Section 'USB selective suspend (power plan)' { powercfg /query SCHEME_CURRENT 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 }
Section 'Group policy / registry: NLA, NCSI, network list' {
    Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Services\NlaSvc\Parameters\Internet' -ErrorAction SilentlyContinue | Format-List
    Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\NetworkList\Profiles' -ErrorAction SilentlyContinue | ForEach-Object { $p = Get-ItemProperty $_.PSPath; "{0}  cat={1}  created={2}" -f $p.ProfileName, $p.Category, $p.DateCreated }
}

Snapshot 'BEFORE plugging in (Polygon unplugged)'

# ---------------------------------------------------------------- plug in + monitor
if (-not $NoPrompt) {
    Write-Host ""
    Write-Host ">>> Now PLUG IN the Polygon (do NOT start PolyLite yet), then press Enter." -ForegroundColor Cyan
    [void](Read-Host)
}
$plugTime = Get-Date
W ""; W "##### PLUGGED IN at $(Ts). Monitoring for $Minutes min."
Write-Host "Monitoring for $Minutes min. Start PolyLite after about 2 minutes. Note when things freeze."
Write-Host "Columns: time | NetAdapter call | Polygon ping | internet ping | Explorer | PolyLite | Polygon device status"
W "time     netadapter        ping_polygon  ping_inet  explorer  polylite  device"

$end = $plugTime.AddMinutes($Minutes)
$shownHint = $false
while ((Get-Date) -lt $end) {
    $na = Invoke-Limited { (Get-NetAdapter | Measure-Object).Count } 8
    $naTxt = if ($na.Ok) { "ok {0,5}ms" -f $na.Ms } else { 'HANG >8s' }
    $pg = Invoke-Limited ([scriptblock]::Create("if (Test-Connection -ComputerName $PolygonIP -Count 1 -Quiet) { 'ok' } else { 'no' }")) 6
    $pgTxt = if ($pg.Ok) { $pg.Text.Trim() } else { 'HANG' }
    $in = Invoke-Limited { if (Test-Connection -ComputerName 8.8.8.8 -Count 1 -Quiet) { 'ok' } else { 'no' } } 6
    $inTxt = if ($in.Ok) { $in.Text.Trim() } else { 'HANG' }
    $ex = (Get-Process explorer -ErrorAction SilentlyContinue | ForEach-Object { if ($_.Responding) { 'ok' } else { 'NOT-RESP' } }) -join ','
    $pl = if (Get-Process PolyLite -ErrorAction SilentlyContinue) { 'running' } else { '-' }
    $dv = Invoke-Limited { (Get-PnpDevice -PresentOnly | Where-Object InstanceId -match 'VID_0525' | ForEach-Object { "$($_.Class):$($_.Status)" }) -join ',' } 8
    $dvTxt = if ($dv.Ok) { $dv.Text.Trim() } else { 'HANG' }
    if (-not $dvTxt) { $dvTxt = 'absent' }
    $line = "{0}  {1,-16}  {2,-12}  {3,-9}  {4,-8}  {5,-8}  {6}" -f (Ts), $naTxt, $pgTxt, $inTxt, $ex, $pl, $dvTxt
    W $line; Write-Host $line
    if (-not $shownHint -and ((Get-Date) - $plugTime).TotalSeconds -gt 120) { Write-Host ">>> You can start PolyLite now." -ForegroundColor Cyan; $shownHint = $true }
    Start-Sleep -Seconds 4
}

Snapshot 'AFTER monitoring (Polygon plugged in)'

Section 'System event log last 90 min' {
    Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = (Get-Date).AddMinutes(-90) } -ErrorAction SilentlyContinue |
        Where-Object { $_.ProviderName -match '(?i)NDIS|Kernel-PnP|Tcpip|Dhcp|NetworkProfile|rndis|usb|UserPnp|netsetup|NetBT|Resource-Exhaustion|DriverFrameworks|Service Control Manager|Netwtw|e1' } |
        Sort-Object TimeCreated | Format-Table TimeCreated, ProviderName, Id, LevelDisplayName, Message -Wrap
} 60
Section 'NetworkProfile / NCSI / DHCP operational logs' {
    foreach ($log in 'Microsoft-Windows-NetworkProfile/Operational', 'Microsoft-Windows-NCSI/Operational', 'Microsoft-Windows-Dhcp-Client/Operational', 'Microsoft-Windows-Kernel-PnP/Device Configuration', 'Microsoft-Windows-DeviceSetupManager/Admin') {
        "--- $log"
        Get-WinEvent -FilterHashtable @{ LogName = $log; StartTime = (Get-Date).AddMinutes(-90) } -MaxEvents 200 -ErrorAction SilentlyContinue |
            Sort-Object TimeCreated | Format-Table TimeCreated, Id, LevelDisplayName, Message -Wrap
    }
} 60
Section 'Application log: hangs and crashes (explorer, PolyLite)' {
    Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = (Get-Date).AddMinutes(-90) } -ErrorAction SilentlyContinue |
        Where-Object { $_.Id -in 1000, 1001, 1002 } | Format-Table TimeCreated, ProviderName, Id, Message -Wrap
} 60

W ""; W "===== done $(Get-Date -Format o). Abandoned (hung) checks: $script:abandoned"
Write-Host ""
Write-Host "Done. Saved to: $out" -ForegroundColor Green
Write-Host "Please send this file. If checks hung, close this window (they keep running in the background)."
