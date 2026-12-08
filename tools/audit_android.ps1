<#
.SYNOPSIS
  Android audit (gate item): the APK manifest must NOT request INTERNET, and the
  native bundle (extension + llama-server) must be inside the APK.
  Use a RELEASE export: Godot may add INTERNET to debug builds for remote debugging.
.EXAMPLE
  tools\audit_android.ps1 -Apk build\android\AICompanion.apk
#>
param([Parameter(Mandatory = $true)][string]$Apk)
if (-not (Test-Path $Apk)) { Write-Host "APK not found: $Apk" -ForegroundColor Red; exit 2 }
$sdk = $env:ANDROID_HOME
if (-not $sdk) { $sdk = $env:ANDROID_SDK_ROOT }
if (-not $sdk) { $sdk = Join-Path $env:LOCALAPPDATA "Android\Sdk" }
$aapt2 = Get-ChildItem (Join-Path $sdk "build-tools") -Recurse -Filter "aapt2.exe" -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
if (-not $aapt2) { Write-Host "aapt2.exe not found under $sdk\build-tools. Set ANDROID_HOME." -ForegroundColor Red; exit 2 }
$fail = 0
$perms = & $aapt2.FullName dump permissions $Apk
Write-Host "Permissions requested by the APK:" -ForegroundColor Cyan
$perms | ForEach-Object { Write-Host "  $_" }
if ($perms -match "android.permission.INTERNET") { Write-Host "FAIL: INTERNET permission present" -ForegroundColor Red; $fail++ }
else { Write-Host "PASS: no INTERNET permission" -ForegroundColor Green }

$tree = & $aapt2.FullName dump xmltree --file AndroidManifest.xml $Apk
if ($tree -match "extractNativeLibs.*0xffffffff") { Write-Host "PASS: extractNativeLibs=true (llama-server can be executed)" -ForegroundColor Green }
else { Write-Host "FAIL: extractNativeLibs is not true - run tools\patch_android_build.py and re-export" -ForegroundColor Red; $fail++ }

Add-Type -AssemblyName System.IO.Compression.FileSystem
$z = [System.IO.Compression.ZipFile]::OpenRead((Resolve-Path $Apk))
$entries = $z.Entries | ForEach-Object { $_.FullName }
$z.Dispose()
foreach ($need in @("lib/arm64-v8a/libllama_server.so", "libailife")) {
    if ($entries | Where-Object { $_ -like "*$need*" }) { Write-Host "PASS: APK contains $need" -ForegroundColor Green }
    else { Write-Host "FAIL: APK is missing $need (see README: native bundle)" -ForegroundColor Red; $fail++ }
}
if ($fail -eq 0) { Write-Host "ANDROID AUDIT: PASS" -ForegroundColor Green; exit 0 }
Write-Host "ANDROID AUDIT: FAIL ($fail problem(s))" -ForegroundColor Red
exit 1
