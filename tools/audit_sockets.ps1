<#
.SYNOPSIS
  Socket audit (gate item): lists TCP/UDP sockets owned by the app and llama-server.
  PASS = no listening TCP sockets, no UDP endpoints, no established connections.
  AF_UNIX sockets (used for llama-server) are not network sockets and do not show up here.
  Run it WHILE the app is running (game mode, not the editor: the editor opens a debugger port).
.EXAMPLE
  tools\audit_sockets.ps1
#>
$names = @("llama-server", "AICompanion")
$procs = @()
foreach ($n in $names) { $procs += Get-Process -Name $n -ErrorAction SilentlyContinue }
$procs += Get-Process | Where-Object { $_.ProcessName -like "Godot_v*" -and $_.ProcessName -notlike "*console*" }
$procs += Get-Process | Where-Object { $_.ProcessName -like "Godot_v*console*" }
if ($procs.Count -eq 0) { Write-Host "No app processes found. Start the app first." -ForegroundColor Red; exit 2 }
$ids = $procs | Select-Object -ExpandProperty Id -Unique
Write-Host "Auditing processes:" -ForegroundColor Cyan
$procs | Select-Object Id, ProcessName | Sort-Object Id -Unique | Format-Table -AutoSize
$tcp = @(Get-NetTCPConnection -ErrorAction SilentlyContinue | Where-Object { $ids -contains $_.OwningProcess })
$udp = @(Get-NetUDPEndpoint -ErrorAction SilentlyContinue | Where-Object { $ids -contains $_.OwningProcess })
if ($tcp.Count -gt 0) { Write-Host "TCP sockets:" -ForegroundColor Yellow; $tcp | Select-Object LocalAddress, LocalPort, RemoteAddress, RemotePort, State, OwningProcess | Format-Table -AutoSize }
if ($udp.Count -gt 0) { Write-Host "UDP endpoints:" -ForegroundColor Yellow; $udp | Select-Object LocalAddress, LocalPort, OwningProcess | Format-Table -AutoSize }
if ($tcp.Count -eq 0 -and $udp.Count -eq 0) {
    Write-Host "SOCKET AUDIT: PASS - no TCP/UDP sockets owned by the app." -ForegroundColor Green
    exit 0
}
Write-Host "SOCKET AUDIT: FAIL - see the sockets listed above." -ForegroundColor Red
exit 1
