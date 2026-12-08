<#
.SYNOPSIS  Creates a LOCAL signing key for release APKs (sideloading only) and prints the env vars Godot needs.
.EXAMPLE   tools\make_keystore.ps1
#>
param([string]$Password = "aicompanion-local", [string]$Out = "")
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if ($Out -eq "") { $Out = Join-Path $Root "tools\_cache\release.keystore" }
$keytool = Get-Command keytool.exe -ErrorAction SilentlyContinue
if (-not $keytool -and $env:JAVA_HOME) { $keytool = Get-Command (Join-Path $env:JAVA_HOME "bin\keytool.exe") -ErrorAction SilentlyContinue }
if (-not $keytool) { Write-Host "keytool not found. Install JDK 17 and set JAVA_HOME." -ForegroundColor Red; exit 2 }
New-Item -ItemType Directory -Force -Path (Split-Path $Out) | Out-Null
if (-not (Test-Path $Out)) {
    & $keytool.Source -genkeypair -v -keystore $Out -alias aicompanion -keyalg RSA -keysize 2048 -validity 10000 -storepass $Password -keypass $Password -dname "CN=AI Companion Local,O=Local,C=US"
}
Write-Host "Keystore: $Out"
Write-Host "Run these in the SAME PowerShell window before exporting / starting the Godot editor:"
Write-Host "  `$env:GODOT_ANDROID_KEYSTORE_RELEASE_PATH = '$Out'"
Write-Host "  `$env:GODOT_ANDROID_KEYSTORE_RELEASE_USER = 'aicompanion'"
Write-Host "  `$env:GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD = '$Password'"
