# Disposable CI only. No raw Security records, command lines or IPs are exported.
function Start-StartupAudit($backup) {
  if ($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted') {
    throw 'Startup auditing runs only on a disposable GitHub-hosted runner'
  }
  & auditpol.exe /backup "/file:$backup" | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'Could not back up runner audit policy' }
  foreach ($setting in @(
    @{ Guid='{0CCE9226-69AE-11D9-BED3-505054503030}'; Failure='enable' },
    @{ Guid='{0CCE922B-69AE-11D9-BED3-505054503030}'; Failure='disable' }
  )) {
    & auditpol.exe /set "/subcategory:$($setting.Guid)" '/success:enable' "/failure:$($setting.Failure)" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not enable runner audit category $($setting.Guid)" }
  }
  return (Get-WinEvent -LogName Security -MaxEvents 1).RecordId
}
function Restore-StartupAudit($backup) {
  if (!(Test-Path -LiteralPath $backup)) { return }
  & auditpol.exe /restore "/file:$backup" | Out-Null
  if ($LASTEXITCODE -ne 0) { throw 'Could not restore runner audit policy' }
  Remove-Item -LiteralPath $backup
}
function Get-AuditPid([string]$number) {
  if ($number -match '^0x[0-9a-f]+$') { return [Convert]::ToInt64($number.Substring(2),16) }
  if ($number -match '^\d+$') { return [long]$number }
  return -1L
}
function Get-AuditEventFields([xml]$xml) {
  $result = @{}
  foreach ($node in $xml.Event.EventData.Data) { $result[$node.GetAttribute('Name')] = $node.InnerText }
  return $result
}
function Get-AddressKind([string]$address) {
  $ip = $null
  if (![Net.IPAddress]::TryParse($address,[ref]$ip)) { return 'unknown' }
  if ($ip.IsIPv4MappedToIPv6) { $ip = $ip.MapToIPv4() }
  if ([Net.IPAddress]::IsLoopback($ip)) { return 'loopback' }
  return 'non-loopback'
}
function Get-AuditClass($id,$fields,$tree,[long]$controlPid,[int]$tcpPort,[int]$udpPort) {
  if ($id -ne 5156 -and $id -ne 5157) { return }
  $process = Get-AuditPid $fields.ProcessID
  if ($fields.Direction -ne '%%14593') { return }
  $kind = Get-AddressKind $fields.DestAddress
  if ($process -eq $controlPid -and $id -eq 5156 -and $kind -eq 'loopback') {
    if ($fields.Protocol -eq '6' -and $fields.DestPort -eq [string]$tcpPort) { return 'tcp-control' }
    if ($fields.Protocol -eq '17' -and $fields.DestPort -eq [string]$udpPort) { return 'udp-control' }
  }
  $name = [IO.Path]::GetFileName($fields.Application)
  if ($tree.ContainsKey($process) -and $name -ieq $tree[$process]) {
    $actor = if ($name -ieq 'trorpad.exe') { 'host' } else { 'runtime' }
    return "$actor-${id}-$kind"
  }
}
function Send-LoopbackControls {
  $tcp = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
  $client = [Net.Sockets.TcpClient]::new()
  $recv = [Net.Sockets.UdpClient]::new([Net.IPEndPoint]::new([Net.IPAddress]::Loopback,0))
  $send = [Net.Sockets.UdpClient]::new()
  try {
    $tcp.Start()
    $tcpPort = $tcp.LocalEndpoint.Port
    $client.Connect([Net.IPAddress]::Loopback,$tcpPort)
    $accepted = $tcp.AcceptTcpClient()
    $accepted.Dispose()
    $udpPort = $recv.Client.LocalEndPoint.Port
    [void]$send.Send([byte[]]@(1),1,[Net.IPEndPoint]::new([Net.IPAddress]::Loopback,$udpPort))
    return [pscustomobject]@{ Tcp=$tcpPort; Udp=$udpPort }
  } finally { $client.Dispose(); $tcp.Stop(); $recv.Dispose(); $send.Dispose() }
}
function Measure-StartupAudit([long]$first,[long]$last,[long]$hostProcess,$ports) {
  $xpath = "*[System[(EventID=4688 or EventID=5156 or EventID=5157) and (EventRecordID > $first) and (EventRecordID <= $last)]]"
  $events = @(Get-WinEvent -LogName Security -FilterXPath $xpath -Oldest)
  $tree = @{}
  $counts = @{}
  foreach ($e in $events) {
    $f = Get-AuditEventFields ([xml]$e.ToXml())
    if ($e.Id -eq 4688) {
      $p = Get-AuditPid $f.NewProcessId
      $creator = Get-AuditPid $f.ProcessId
      $name = [IO.Path]::GetFileName($f.NewProcessName)
      if (($p -eq $hostProcess -and $name -ieq 'trorpad.exe') -or
          ($name -ieq 'msedgewebview2.exe' -and $tree.ContainsKey($creator))) {
        $tree[$p] = $name
      } else {
        [void]$tree.Remove($p)
      }
      continue
    }
    $kind = Get-AuditClass $e.Id $f $tree $PID $ports.Tcp $ports.Udp
    if ($kind) { $counts[$kind] = [int]$counts[$kind] + 1 }
  }
  $runtime = @($tree.Values | Where-Object { $_ -ieq 'msedgewebview2.exe' }).Count
  $nonLocal = @($counts.Keys | Where-Object { $_ -match '^runtime-\d+-(non-loopback|unknown)$' })
  return [pscustomobject]@{
    HostObserved=$tree.ContainsKey($hostProcess)
    RuntimeProcesses=$runtime
    TcpControl=[int]$counts['tcp-control']
    UdpControl=[int]$counts['udp-control']
    Counts=$counts
    RuntimeOutsideLoopback=$nonLocal.Count -gt 0
  }
}
