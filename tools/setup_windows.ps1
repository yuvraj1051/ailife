<#
.SYNOPSIS
  One-time setup of the AI Companion project on Windows (run in PowerShell, needs internet ONCE).

.DESCRIPTION
  Downloads and installs, inside the project folder (nothing is installed system-wide):
    * Godot 4.7.2 (portable)                        -> tools\_godot\
    * godot-vrm importer addon (VRM support)       -> addons\
    * llama.cpp llama-server for Windows (CPU build, optional Vulkan build) -> bin\llama\
    * language models (GGUF) from Hugging Face      -> models\llm\
    * CC0 VRoid sample avatars (OpenGameArt)        -> avatars\
  Then imports the project and runs the unit tests.
  Optional: Godot export templates (Windows + Android only, to save disk space).

  Everything is re-runnable: files that already exist are skipped.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\setup_windows.ps1
  powershell -ExecutionPolicy Bypass -File tools\setup_windows.ps1 -Vulkan -WithTemplates
  powershell -ExecutionPolicy Bypass -File tools\setup_windows.ps1 -SkipModels
#>
param(
    [string]$GodotVersion = "4.7.2",
    [string]$GodotExe = "",                 # use an existing Godot instead of downloading
    [switch]$Vulkan,                        # also install the llama.cpp Vulkan build (Intel iGPU test)
    [switch]$SkipModels,
    [switch]$IncludeTiny,                   # also download the 0.8B model
    [switch]$WithTemplates,                 # Godot export templates (Windows + Android only)
    [string]$AvatarPattern = "base_female|avatarsample"
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$Cache = Join-Path $Root "tools\_cache"
$GodotDir = Join-Path $Root "tools\_godot"
New-Item -ItemType Directory -Force -Path $Cache, $GodotDir | Out-Null
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Say($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Warn($msg) { Write-Host "!!  $msg" -ForegroundColor Yellow }

function Download($url, $dest) {
    if (Test-Path $dest) { Say "already downloaded: $(Split-Path $dest -Leaf)"; return }
    Say "downloading $url"
    $tmp = "$dest.part"
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curl) {
        & curl.exe -L --fail --retry 3 -C - --progress-bar -o $tmp $url
        if ($LASTEXITCODE -ne 0) { throw "download failed: $url" }
    } else {
        Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing
    }
    Move-Item -Force $tmp $dest
}

function Get-Json($url) {
    return Invoke-RestMethod -Uri $url -Headers @{ "User-Agent" = "ai-companion-setup" }
}

# ---------------------------------------------------------------- 1. Godot --
if ($GodotExe -ne "" -and (Test-Path $GodotExe)) {
    $Godot = $GodotExe
    Say "using existing Godot: $Godot"
} else {
    $existing = Get-ChildItem $GodotDir -Filter "Godot_v*win64.exe" -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike "*console*" } | Select-Object -First 1
    if (-not $existing) {
        $zip = Join-Path $Cache "godot_$GodotVersion.zip"
        $url = "https://github.com/godotengine/godot-builds/releases/download/$GodotVersion-stable/Godot_v$GodotVersion-stable_win64.exe.zip"
        try { Download $url $zip } catch {
            Write-Host "Could not download Godot automatically. Download Godot $GodotVersion (Standard, not .NET) from https://godotengine.org/download/windows/ and re-run with:  -GodotExe C:\path\to\Godot_v$GodotVersion-stable_win64.exe" -ForegroundColor Red
            exit 2
        }
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $GodotDir)
        $existing = Get-ChildItem $GodotDir -Filter "Godot_v*win64.exe" | Where-Object { $_.Name -notlike "*console*" } | Select-Object -First 1
    }
    $Godot = $existing.FullName
    Say "Godot ready: $Godot"
}
$GodotConsole = $Godot -replace "\.exe$", "_console.exe"
if (-not (Test-Path $GodotConsole)) { $GodotConsole = $Godot }

# ----------------------------------------------------- 2. export templates --
if ($WithTemplates) {
    $tplDir = Join-Path $env:APPDATA "Godot\export_templates\$GodotVersion.stable"
    if (-not (Test-Path (Join-Path $tplDir "version.txt"))) {
        $tpz = Join-Path $Cache "templates_$GodotVersion.tpz"
        Download "https://github.com/godotengine/godot-builds/releases/download/$GodotVersion-stable/Godot_v$GodotVersion-stable_export_templates.tpz" $tpz
        New-Item -ItemType Directory -Force -Path $tplDir | Out-Null
        $keep = @("windows_release_x86_64.exe", "windows_debug_x86_64.exe", "windows_release_x86_64_console.exe", "windows_debug_x86_64_console.exe",
                  "android_release.apk", "android_debug.apk", "android_source.zip", "version.txt")
        $z = [System.IO.Compression.ZipFile]::OpenRead($tpz)
        try {
            foreach ($e in $z.Entries) {
                if ($keep -contains $e.Name -and $e.FullName -like "templates/*") {
                    [System.IO.Compression.ZipFileExtensions]::ExtractToFile($e, (Join-Path $tplDir $e.Name), $true)
                }
            }
        } finally { $z.Dispose() }
        Say "export templates (Windows + Android only) installed to $tplDir"
        Remove-Item $tpz -Force
    } else { Say "export templates already installed" }
}

# ---------------------------------------------------------- 3. godot-vrm ----
$vrmPlugin = Join-Path $Root "addons\vrm\plugin.cfg"
if (-not (Test-Path $vrmPlugin)) {
    $zip = Join-Path $Cache "godot-vrm.zip"
    Download "https://github.com/V-Sekai/godot-vrm/archive/refs/heads/master.zip" $zip
    $tmp = Join-Path $Cache "godot-vrm-x"
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $tmp)
    $src = Get-ChildItem $tmp -Directory | Select-Object -First 1
    $addons = Join-Path $src.FullName "addons"
    if (-not (Test-Path $addons)) { throw "godot-vrm archive has no 'addons' folder - layout changed? Install it manually (README step 3)." }
    New-Item -ItemType Directory -Force -Path (Join-Path $Root "addons") | Out-Null
    Copy-Item -Path (Join-Path $addons "*") -Destination (Join-Path $Root "addons") -Recurse -Force
    Remove-Item $tmp -Recurse -Force
}
if (Test-Path $vrmPlugin) { Say "godot-vrm addon installed" } else { Warn "addons\vrm\plugin.cfg not found - install the V-Sekai/godot-vrm addon manually (README step 3)." }

# ------------------------------------------------------------ 4. llama.cpp --
function Install-Llama($kind, $patterns) {
    $dest = Join-Path $Root "bin\llama\$kind"
    if (Test-Path (Join-Path $dest "llama-server.exe")) { Say "llama-server ($kind) already installed"; return }
    $rel = Get-Json "https://api.github.com/repos/ggml-org/llama.cpp/releases/latest"
    $asset = $null
    foreach ($p in $patterns) {
        $asset = $rel.assets | Where-Object { $_.name -match $p } | Select-Object -First 1
        if ($asset) { break }
    }
    if (-not $asset) {
        Warn "no llama.cpp asset matched for '$kind' in release $($rel.tag_name). Available Windows assets:"
        $rel.assets | Where-Object { $_.name -like "*win*" } | ForEach-Object { Write-Host "    $($_.name)" }
        Warn "Download the right zip manually and extract it to $dest (README step 4)."
        return
    }
    $zip = Join-Path $Cache $asset.name
    Download $asset.browser_download_url $zip
    if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $dest)
    # some archives wrap everything in one folder
    if (-not (Test-Path (Join-Path $dest "llama-server.exe"))) {
        $found = Get-ChildItem $dest -Recurse -Filter "llama-server.exe" | Select-Object -First 1
        if ($found) {
            Get-ChildItem $found.Directory.FullName | Move-Item -Destination $dest -Force
        }
    }
    if (Test-Path (Join-Path $dest "llama-server.exe")) { Say "llama-server ($kind) installed from $($asset.name) [$($rel.tag_name)]" }
    else { Warn "llama-server.exe not found after extracting $($asset.name)" }
}
Install-Llama "cpu" @('^llama-.*-bin-win-cpu-x64\.zip$', '^llama-.*-bin-win-avx2-x64\.zip$')
if ($Vulkan) { Install-Llama "vulkan" @('^llama-.*-bin-win-vulkan-x64\.zip$') }

# -------------------------------------------------------------- 5. models ---
function Install-Model($label, $repos) {
    $dir = Join-Path $Root "models\llm"
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    foreach ($repo in $repos) {
        try {
            $info = Get-Json "https://huggingface.co/api/models/$repo"
        } catch { continue }
        $file = $info.siblings | Where-Object { $_.rfilename -match '(?i)Q4_K_M\.gguf$' -and $_.rfilename -notmatch '(?i)mmproj|UD-' } | Select-Object -First 1
        if (-not $file) { continue }
        $name = Split-Path $file.rfilename -Leaf
        $dest = Join-Path $dir $name
        if (Test-Path $dest) { Say "model already present: $name"; return }
        Say "model $label from $repo : $name"
        Download "https://huggingface.co/$repo/resolve/main/$($file.rfilename)" $dest
        return
    }
    Warn "could not find a Q4_K_M GGUF for $label automatically. Download one manually into models\llm (README step 5)."
}
if (-not $SkipModels) {
    Install-Model "Qwen3.5-4B" @("unsloth/Qwen3.5-4B-GGUF", "bartowski/Qwen_Qwen3.5-4B-GGUF", "Qwen/Qwen3.5-4B-GGUF")
    Install-Model "Qwen3.5-2B" @("unsloth/Qwen3.5-2B-GGUF", "bartowski/Qwen_Qwen3.5-2B-GGUF", "Qwen/Qwen3.5-2B-GGUF")
    if ($IncludeTiny) { Install-Model "Qwen3.5-0.8B" @("unsloth/Qwen3.5-0.8B-GGUF", "bartowski/Qwen_Qwen3.5-0.8B-GGUF", "Qwen/Qwen3.5-0.8B-GGUF") }
}

# ------------------------------------------------------------ 6. avatars ----
$avatarDir = Join-Path $Root "avatars"
New-Item -ItemType Directory -Force -Path $avatarDir | Out-Null
if (-not (Get-ChildItem $avatarDir -Filter "*.vrm" -ErrorAction SilentlyContinue)) {
    try {
        $page = Invoke-WebRequest -Uri "https://opengameart.org/content/vroid-studio-cc0-models" -UseBasicParsing -Headers @{ "User-Agent" = "ai-companion-setup" }
        $links = [regex]::Matches($page.Content, 'href="([^"]+\.zip)"') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique
        $picked = $links | Where-Object { $_ -match "(?i)$AvatarPattern" }
        if (-not $picked) { Warn "no avatar zips matched '$AvatarPattern' on the OpenGameArt page. Links found: $($links -join ', ')" }
        foreach ($l in $picked) {
            $url = if ($l -like "http*") { $l } else { "https://opengameart.org" + $l }
            $zipName = [System.Uri]::UnescapeDataString((Split-Path $url -Leaf))
            $zip = Join-Path $Cache $zipName
            Download $url $zip
            $tmp = Join-Path $Cache ("av_" + [IO.Path]::GetFileNameWithoutExtension($zipName))
            if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
            [System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $tmp)
            Get-ChildItem $tmp -Recurse -Filter "*.vrm" | ForEach-Object { Copy-Item $_.FullName (Join-Path $avatarDir $_.Name) -Force }
            $licDir = Join-Path $Root ("licenses\vroid-cc0\" + [IO.Path]::GetFileNameWithoutExtension($zipName))
            New-Item -ItemType Directory -Force -Path $licDir | Out-Null
            Get-ChildItem $tmp -Recurse -File | Where-Object { $_.Extension -in ".txt", ".md", ".pdf" } | ForEach-Object { Copy-Item $_.FullName $licDir -Force }
            Remove-Item $tmp -Recurse -Force
        }
    } catch {
        Warn "avatar download failed: $($_.Exception.Message). Put any .vrm into avatars\ manually (README step 6)."
    }
}
$count = (Get-ChildItem $avatarDir -Filter "*.vrm" -ErrorAction SilentlyContinue | Measure-Object).Count
Say "$count avatar(s) in avatars\  (check the licence text in licenses\ before shipping anything)"

# ------------------------------------------------ 7. import + unit tests -----
Say "importing the project (creates the .godot cache, imports the VRM files; can take a minute)"
& $GodotConsole --headless --path $Root --import
& $GodotConsole --headless --path $Root --import
Say "running unit tests"
& $GodotConsole --headless --path $Root -s res://tests/run_tests.gd
$testExit = $LASTEXITCODE

Write-Host ""
if ($testExit -eq 0) { Write-Host "SETUP COMPLETE - unit tests passed." -ForegroundColor Green }
else { Warn "unit tests reported failures (exit $testExit). Send me the output above." }
Write-Host @"

Next steps
  1. Native socket extension (needed for the air-gapped UNIX-socket mode):
     push this folder to a GitHub repository, run the "build-native" workflow, download the artifact
     'ailife-native-bundle' and install it:   tools\install_native_bundle.ps1 -Zip <downloaded zip>
     (README step 4). Until then you can test with the loopback fallback (NOT air-gapped):
         tools\run_windows.ps1 -Loopback
  2. Run the app:        powershell -ExecutionPolicy Bypass -File tools\run_windows.ps1
  3. Automated gate:     powershell -ExecutionPolicy Bypass -File tools\run_windows.ps1 -SelfTest
"@
