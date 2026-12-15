@echo off
setlocal EnableExtensions DisableDelayedExpansion
title Criminal Profile Retune - Installer
set "CPR_SCRIPT_PATH=%~f0"
set "CPR_SCRIPT_DIR=%~dp0"
set "CPR_ARG1=%~1"
set "CPR_ARG2=%~2"
set "CPR_ARG3=%~3"
set "CPR_NONINTERACTIVE=0"
if /I "%~1"=="/install" set "CPR_NONINTERACTIVE=1"
if /I "%~1"=="/uninstall" set "CPR_NONINTERACTIVE=1"
if /I "%~1"=="/help" set "CPR_NONINTERACTIVE=1"
if "%~1"=="/?" set "CPR_NONINTERACTIVE=1"
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS_EXE%" set "PS_EXE=powershell.exe"
set "PSModulePath="
"%PS_EXE%" -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; $p=$env:CPR_SCRIPT_PATH; $src=[System.IO.File]::ReadAllText($p); $m='#__CPR_'+'PS_START__'; $i=$src.IndexOf($m); if($i -lt 0){throw 'Installer payload not found.'}; $code=$src.Substring($i+$m.Length); & ([scriptblock]::Create($code))"
set "CPR_EXIT=%ERRORLEVEL%"
if not "%CPR_EXIT%"=="0" (
    if "%CPR_NONINTERACTIVE%"=="0" (
        echo.
        echo [ERROR] Installer exited with code %CPR_EXIT%.
        pause
    )
)
exit /b %CPR_EXIT%
#__CPR_PS_START__

# Criminal Profile Retune - 1-Click Installer
#  - Optionally downloads and installs the LATEST VISE release (letilav0/VISE)
#    via GitHub Releases API (never hardcoded to a fixed build number).
#  - Installs or uninstalls scripts\criminal_profile_retune.luau into your runner folder.
#
# CLI Usage:
#   Install-Mod.bat /install "<runner_dir>" [/skipvise]
#   Install-Mod.bat /uninstall "<runner_dir>"
#   Install-Mod.bat /help

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch { }

$MOD_NAME      = 'Criminal Profile Retune'
$MOD_FILE      = 'criminal_profile_retune.luau'
$VISE_REPO     = 'letilav0/VISE'
$VISE_ASSET_RE = '^VISE-Runner-Bundle-.*-windows-x64\.zip$'

$RUNNER_EXES = @(
    'vodka.exe', 'larp.exe', 'larpcity.exe', 'larp-city.exe', 'larp-dilih.exe',
    'larpslop.exe', 'dilih.exe', 'vesper.exe', 'victory.exe', 'revictory.exe',
    'foxhound.exe', 'darner.exe', 'oceandrive.exe', 'minixs.exe', 'jaxe.exe',
    'gimzzy.exe', 'ditto.exe', 'vice.exe', 'scarlett.exe'
)

$Interactive = ($env:CPR_NONINTERACTIVE -ne '1')
$ScriptDir   = ([System.IO.Path]::GetFullPath($env:CPR_SCRIPT_DIR)).TrimEnd('\')
$SourceMod   = Join-Path $ScriptDir ("scripts\" + $MOD_FILE)
if (-not (Test-Path $SourceMod)) {
    $AltSource = Join-Path $ScriptDir $MOD_FILE
    if (Test-Path $AltSource) { $SourceMod = $AltSource }
}

function Write-Info([string]$t) { Write-Host "  [..] $t" -ForegroundColor Gray }
function Write-Ok([string]$t)   { Write-Host "  [OK] $t" -ForegroundColor Green }
function Write-Warn([string]$t) { Write-Host "  [!!] $t" -ForegroundColor Yellow }
function Write-Err([string]$t)  { Write-Host "  [XX] $t" -ForegroundColor Red }

function Show-Banner {
    if ($Interactive) { try { Clear-Host } catch { } }
    Write-Host ''
    Write-Host '==================================================================' -ForegroundColor Cyan
    Write-Host "  $MOD_NAME - Installer (GTA VI / VISE)" -ForegroundColor White
    Write-Host '==================================================================' -ForegroundColor Cyan
    Write-Host '  VISE: https://github.com/letilav0/VISE (always fetches latest)' -ForegroundColor DarkGray
    Write-Host ''
}

function Resolve-RunnerDir([string]$rawPath) {
    if ([string]::IsNullOrWhiteSpace($rawPath)) { return $null }
    $clean = $rawPath.Trim().Trim('"')
    if (-not (Test-Path $clean)) { return $null }
    if (-not (Test-Path $clean -PathType Container)) {
        $clean = Split-Path -Parent $clean
    }
    $clean = ([System.IO.Path]::GetFullPath($clean)).TrimEnd('\')
    foreach ($exe in $RUNNER_EXES) {
        if (Test-Path (Join-Path $clean $exe)) {
            return @{ Dir = $clean; Exe = $exe }
        }
    }
    # Check common `bin` subfolder (e.g. Larp)
    $binDir = Join-Path $clean 'bin'
    if (Test-Path $binDir -PathType Container) {
        foreach ($exe in $RUNNER_EXES) {
            if (Test-Path (Join-Path $binDir $exe)) {
                return @{ Dir = $binDir; Exe = $exe }
            }
        }
    }
    return $null
}

function Select-RunnerFolderInteractive([string]$initialArg) {
    if (-not [string]::IsNullOrWhiteSpace($initialArg)) {
        $found = Resolve-RunnerDir $initialArg
        if ($null -ne $found) { return $found }
    }
    while ($true) {
        Write-Host '  Enter or paste your runner folder (containing vodka.exe, larp.exe, victory.exe, etc.)' -ForegroundColor White
        Write-Host '  Or type B to browse, or 0 to cancel.' -ForegroundColor DarkGray
        $input = Read-Host '  Runner folder'
        if ($null -eq $input -or $input.Trim() -eq '0') { return $null }
        if ($input.Trim().ToLowerInvariant() -eq 'b') {
            try {
                Add-Type -AssemblyName System.Windows.Forms
                $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
                $dlg.Description = 'Select your GTA VI runner folder (containing vodka.exe / larp.exe / victory.exe)'
                if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
                    $input = $dlg.SelectedPath
                } else {
                    continue
                }
            } catch {
                Write-Warn 'Folder browser unavailable; paste the path directly.'
                continue
            }
        }
        $found = Resolve-RunnerDir $input
        if ($null -ne $found) {
            Write-Ok "Detected $($found.Exe) in $($found.Dir)"
            return $found
        }
        Write-Err 'No supported runner executable (vodka.exe, larp.exe, victory.exe, etc.) found in that folder.'
        Write-Host ''
    }
}

function Test-ViseInstalled([string]$runnerDir) {
    return (Test-Path (Join-Path $runnerDir 'vise_core.dll')) -and (Test-Path (Join-Path $runnerDir 'xinput1_4.dll'))
}

function Install-LatestVise([string]$runnerDir) {
    Write-Info "Checking latest VISE release on GitHub ($VISE_REPO)..."
    $headers = @{ 'User-Agent' = 'Criminal-Profile-Retune-Installer'; 'Accept' = 'application/vnd.github+json' }
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$VISE_REPO/releases/latest" -Headers $headers -UseBasicParsing
    $tag = $release.tag_name
    $asset = $release.assets | Where-Object { $_.name -match $VISE_ASSET_RE } | Select-Object -First 1
    if ($null -eq $asset) {
        throw "Could not find a Windows x64 VISE Runner Bundle asset in release $tag."
    }

    $workDir = Join-Path $env:TEMP ("CPR-VISE-" + [System.Guid]::NewGuid().ToString('N').Substring(0, 8))
    $zipPath = Join-Path $workDir $asset.name
    $extractDir = Join-Path $workDir 'extract'
    New-Item -ItemType Directory -Path $workDir -Force | Out-Null

    try {
        Write-Info "Downloading $($asset.name) ($tag)..."
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zipPath -Headers $headers -UseBasicParsing
        Write-Info 'Extracting VISE bundle...'
        Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force

        $viseInstaller = Get-ChildItem -Path $extractDir -Filter 'Install-VISE.cmd' -Recurse | Select-Object -First 1
        if ($null -eq $viseInstaller) {
            throw 'Install-VISE.cmd not found inside downloaded VISE bundle.'
        }

        Write-Info "Running VISE's official installer ($tag)..."
        & $viseInstaller.FullName /install $runnerDir
        if ($LASTEXITCODE -ne 0) {
            throw "Install-VISE.cmd failed with exit code $LASTEXITCODE (make sure the game is closed)."
        }
        Write-Ok "VISE $tag installed / updated successfully."
    } finally {
        Remove-Item -Path $workDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Do-Install([string]$runnerDir, [bool]$installVise) {
    if (-not (Test-Path $SourceMod)) {
        throw "Mod file not found: $SourceMod"
    }
    if ($installVise) {
        Install-LatestVise $runnerDir
    } elseif (-not (Test-ViseInstalled $runnerDir)) {
        Write-Warn 'VISE does not appear to be installed in this folder yet. The mod requires VISE to run.'
    }

    $destScripts = Join-Path $runnerDir 'scripts'
    if (-not (Test-Path $destScripts)) {
        New-Item -ItemType Directory -Path $destScripts -Force | Out-Null
    }
    $destFile = Join-Path $destScripts $MOD_FILE
    Copy-Item -Path $SourceMod -Destination $destFile -Force
    Write-Ok "Installed $MOD_FILE -> $destFile"
}

function Do-Uninstall([string]$runnerDir) {
    $destFile = Join-Path (Join-Path $runnerDir 'scripts') $MOD_FILE
    if (Test-Path $destFile) {
        Remove-Item -Path $destFile -Force
        Write-Ok "Removed $destFile (VISE and other mods untouched)."
    } else {
        Write-Warn "$MOD_FILE was not found in $runnerDir\scripts\."
    }
}

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------
$arg1 = if ($env:CPR_ARG1) { $env:CPR_ARG1.Trim() } else { '' }
$arg2 = if ($env:CPR_ARG2) { $env:CPR_ARG2.Trim() } else { '' }
$arg3 = if ($env:CPR_ARG3) { $env:CPR_ARG3.Trim() } else { '' }

if ($arg1 -eq '/help' -or $arg1 -eq '/?') {
    Write-Host "$MOD_NAME Installer"
    Write-Host '  Install-Mod.bat                              Interactive menu'
    Write-Host '  Install-Mod.bat /install "<runner_dir>"      Install latest VISE + mod'
    Write-Host '  Install-Mod.bat /install "<runner_dir>" /skipvise   Install mod only'
    Write-Host '  Install-Mod.bat /uninstall "<runner_dir>"    Remove mod only'
    exit 0
}

if ($arg1 -ieq '/install') {
    $found = Resolve-RunnerDir $arg2
    if ($null -eq $found) { Write-Err "Runner executable not found in: $arg2"; exit 1 }
    $skipVise = ($arg3 -ieq '/skipvise')
    Do-Install $found.Dir (-not $skipVise)
    exit 0
}

if ($arg1 -ieq '/uninstall') {
    $found = Resolve-RunnerDir $arg2
    if ($null -eq $found) { Write-Err "Runner executable not found in: $arg2"; exit 1 }
    Do-Uninstall $found.Dir
    exit 0
}

# Interactive menu
Show-Banner
Write-Host '  [1] Install / Update' -ForegroundColor White
Write-Host '  [2] Uninstall' -ForegroundColor White
Write-Host '  [0] Exit' -ForegroundColor DarkGray
Write-Host ''
$choice = Read-Host '  Choose an option'
if ($choice -ne '1' -and $choice -ne '2') { exit 0 }

Write-Host ''
$runner = Select-RunnerFolderInteractive $arg1
if ($null -eq $runner) { exit 0 }

if ($choice -eq '2') {
    Do-Uninstall $runner.Dir
    Write-Host ''
    Read-Host '  Press Enter to exit' | Out-Null
    exit 0
}

$hasVise = Test-ViseInstalled $runner.Dir
Write-Host ''
if ($hasVise) {
    Write-Ok 'Existing VISE installation detected in this folder.'
    Write-Host '  [1] Update VISE to latest release + Install mod' -ForegroundColor White
    Write-Host '  [2] Install mod only (keep existing VISE) [Default]' -ForegroundColor Green
} else {
    Write-Warn 'No VISE installation detected in this folder.'
    Write-Host '  [1] Download & install latest VISE + Install mod [Default]' -ForegroundColor Green
    Write-Host '  [2] Install mod only (skip VISE)' -ForegroundColor White
}
Write-Host '  [0] Cancel' -ForegroundColor DarkGray
Write-Host ''
$vChoice = Read-Host '  Choose an option'
if ($vChoice -eq '0') { exit 0 }
if ([string]::IsNullOrWhiteSpace($vChoice)) {
    $vChoice = if ($hasVise) { '2' } else { '1' }
}

Write-Host ''
Do-Install $runner.Dir ($vChoice -eq '1')
Write-Host ''
Write-Ok 'All done! Launch your game as usual.'
Read-Host '  Press Enter to exit' | Out-Null
exit 0
