<#
.SYNOPSIS  Unpacks the native bundle built by GitHub Actions into the project.
.EXAMPLE   tools\install_native_bundle.ps1 -Zip $HOME\Downloads\ailife-native-bundle.zip
#>
param([Parameter(Mandatory = $true)][string]$Zip)
$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not (Test-Path $Zip)) { Write-Host "zip not found: $Zip" -ForegroundColor Red; exit 2 }
Expand-Archive -Path $Zip -DestinationPath $Root -Force
Get-ChildItem (Join-Path $Root "bin") -Recurse -File | Where-Object { $_.Name -like "libailife*" -or $_.Name -like "libllama_server*" } | ForEach-Object { Write-Host "installed: $($_.FullName.Substring($Root.Length + 1))" }
