<#
.SYNOPSIS  Runs the project (game, not editor) with the portable Godot from setup_windows.ps1.
.EXAMPLE
  tools\run_windows.ps1                 # normal run
  tools\run_windows.ps1 -SelfTest       # automated Milestone-1 gate checks, writes logs, exits
  tools\run_windows.ps1 -Benchmark      # benchmark all models/backends on start
  tools\run_windows.ps1 -Compat         # use the OpenGL "Compatibility" renderer (old Intel drivers)
  tools\run_windows.ps1 -Editor         # open the Godot editor instead
  tools\run_windows.ps1 -Loopback       # TEST ONLY: allow loopback TCP when the native extension is not built yet (NOT air-gapped)
#>
param([switch]$SelfTest, [switch]$Benchmark, [switch]$Compat, [switch]$Editor, [switch]$Loopback, [string]$GodotExe = "")
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if ($GodotExe -eq "") {
    $g = Get-ChildItem (Join-Path $Root "tools\_godot") -Filter "Godot_v*win64.exe" -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike "*console*" } | Select-Object -First 1
    if (-not $g) { Write-Host "Godot not found. Run tools\setup_windows.ps1 first or pass -GodotExe." -ForegroundColor Red; exit 2 }
    $GodotExe = $g.FullName
}
$exe = $GodotExe -replace "\.exe$", "_console.exe"
if (-not (Test-Path $exe)) { $exe = $GodotExe }
$godotArgs = @("--path", $Root)
if ($Editor) { $godotArgs = @("--editor") + $godotArgs }
if ($Compat) { $godotArgs += @("--rendering-method", "gl_compatibility") }
$user = @()
if ($SelfTest) { $user += "--selftest" }
if ($Loopback) { $user += "--allow-loopback" }
if ($Benchmark) { $user += "--benchmark" }
if ($user.Count -gt 0) { $godotArgs += "--"; $godotArgs += $user }
Write-Host "$exe $($godotArgs -join ' ')"
& $exe @args
exit $LASTEXITCODE
