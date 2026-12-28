<#
.SYNOPSIS
    Builds a dedicated, zero-F8 bootable SCCM Log Collector USB by reusing the
    boot files and boot.wim from your existing SCCM deployment USB (keeping all
    of your fleet's storage/network drivers without needing Windows ADK).

.NOTES
    Run as Administrator (or double-click Run-Builder.cmd).
    Your source SCCM deployment USB is NEVER modified.
#>

$ErrorActionPreference = 'Stop'

# Ensure elevated
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "[ERROR] Please run this script as Administrator." -ForegroundColor Red
    Pause
    exit 1
}

$scriptDir   = Split-Path -Parent $MyInvocation.MyCommand.Path
$collectorCmd = Join-Path $scriptDir 'Collect-SCCMLogs.cmd'
if (-not (Test-Path $collectorCmd)) {
    Write-Host "[ERROR] Collect-SCCMLogs.cmd not found in: $scriptDir" -ForegroundColor Red
    Pause
    exit 1
}

Write-Host ""
Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host "  SCCM Zero-F8 Log Collector USB Builder" -ForegroundColor Cyan
Write-Host "  (No Windows ADK required - reuses your boot.wim)" -ForegroundColor Cyan
Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host ""

# 1. Pick source SCCM boot USB/folder
$defaultSource = "D:\"
$sourceRoot = Read-Host "Enter source SCCM boot USB root (default: $defaultSource)"
if ([string]::IsNullOrWhiteSpace($sourceRoot)) { $sourceRoot = $defaultSource }
$sourceRoot = $sourceRoot.TrimEnd('\') + '\'

$sourceWim = Join-Path $sourceRoot 'sources\boot.wim'
if (-not (Test-Path $sourceWim)) {
    Write-Host "[ERROR] Could not find $sourceWim" -ForegroundColor Red
    Pause
    exit 1
}
$sourceLetter = $sourceRoot.Substring(0, 1).ToUpper()

# 2. Show removable/USB volumes for target selection
Write-Host ""
Write-Host "Detected removable/USB drives:" -ForegroundColor Yellow
$usbVolumes = Get-Volume | Where-Object {
    $_.DriveLetter -and $_.DriveType -eq 'Removable' -and $_.DriveLetter -ne $sourceLetter
}
if ($usbVolumes) {
    $usbVolumes | Select-Object DriveLetter, FileSystemLabel, FileSystem, @{N='SizeGB';E={[math]::Round($_.Size/1GB,2)}} | Format-Table -AutoSize
} else {
    Write-Host "  (No OTHER removable USB drive detected yet. Plug in your blank collector USB and re-run.)" -ForegroundColor Yellow
    Pause
    exit 1
}

$targetLetter = (Read-Host "Enter TARGET USB drive letter to turn into Log Collector (e.g. F)").Trim().TrimEnd(':','\').ToUpper()
if ([string]::IsNullOrWhiteSpace($targetLetter) -or $targetLetter.Length -ne 1) {
    Write-Host "[ERROR] Invalid drive letter." -ForegroundColor Red
    Pause
    exit 1
}
if ($targetLetter -eq 'C' -or $targetLetter -eq $sourceLetter) {
    Write-Host "[ERROR] Refusing to modify system drive C: or source SCCM drive ${sourceLetter}:." -ForegroundColor Red
    Pause
    exit 1
}

$targetVol = Get-Volume -DriveLetter $targetLetter -ErrorAction SilentlyContinue
if (-not $targetVol -or $targetVol.DriveType -ne 'Removable') {
    Write-Host "[ERROR] Drive ${targetLetter}: is not a Removable USB drive. Aborting for safety." -ForegroundColor Red
    Pause
    exit 1
}

$targetRoot = "${targetLetter}:\"
Write-Host ""
Write-Host "WARNING: This will FORMAT ${targetRoot} ($($targetVol.FileSystemLabel), $([math]::Round($targetVol.Size/1GB,2)) GB) as FAT32!" -ForegroundColor Red
Write-Host "Source SCCM drive ${sourceRoot} will NOT be modified." -ForegroundColor Green
$confirm = Read-Host "Type YES to continue"
if ($confirm -cne 'YES') {
    Write-Host "Cancelled."
    exit 0
}

# Prepare temp workspace
$workDir  = Join-Path $env:TEMP ("SCCM_LogCollector_Build_" + (Get-Date -Format 'yyyyMMdd_HHmmss'))
$mountDir = Join-Path $workDir 'mount'
$workWim  = Join-Path $workDir 'boot.wim'
New-Item -ItemType Directory -Path $mountDir -Force | Out-Null

$mounted = $false
try {
    # 3. Copy boot.wim to temp and inject auto-run script
    Write-Host "`n[1/5] Copying boot.wim to temp workspace..." -ForegroundColor Cyan
    Copy-Item -Path $sourceWim -Destination $workWim -Force
    Set-ItemProperty -Path $workWim -Name IsReadOnly -Value $false

    Write-Host "[2/5] Mounting boot.wim (index 1)..." -ForegroundColor Cyan
    & dism.exe /Mount-Image /ImageFile:"$workWim" /Index:1 /MountDir:"$mountDir"
    if ($LASTEXITCODE -ne 0) { throw "DISM Mount-Image failed (exit code $LASTEXITCODE)." }
    $mounted = $true

    Write-Host "[3/5] Injecting Collect-SCCMLogs.cmd into WinPE..." -ForegroundColor Cyan
    $sys32 = Join-Path $mountDir 'Windows\System32'
    Copy-Item -Path $collectorCmd -Destination (Join-Path $sys32 'Collect-SCCMLogs.cmd') -Force

    # Configure startnet.cmd
    $startnet = Join-Path $sys32 'startnet.cmd'
    if (Test-Path $startnet) { Copy-Item $startnet "$startnet.sccm_bak" -Force }
    @"
wpeinit
call X:\Windows\System32\Collect-SCCMLogs.cmd
"@ | Set-Content -Path $startnet -Encoding ASCII

    # Override winpeshl.ini so SCCM's TSBootShell.exe does NOT launch
    $winpeshl = Join-Path $sys32 'winpeshl.ini'
    if (Test-Path $winpeshl) { Copy-Item $winpeshl "$winpeshl.sccm_bak" -Force }
    @"
[LaunchApps]
%SYSTEMROOT%\System32\wpeinit.exe
%SYSTEMROOT%\System32\cmd.exe, "/c X:\Windows\System32\Collect-SCCMLogs.cmd"
"@ | Set-Content -Path $winpeshl -Encoding ASCII

    Write-Host "[4/5] Committing and unmounting boot.wim..." -ForegroundColor Cyan
    & dism.exe /Unmount-Image /MountDir:"$mountDir" /Commit
    if ($LASTEXITCODE -ne 0) { throw "DISM Unmount-Image /Commit failed (exit code $LASTEXITCODE)." }
    $mounted = $false

    # 4. Format target USB as FAT32 (for universal UEFI boot & Windows readability)
    Write-Host "[5/5] Formatting ${targetRoot} as FAT32 and copying boot files..." -ForegroundColor Cyan
    Format-Volume -DriveLetter $targetLetter -FileSystem FAT32 -NewFileSystemLabel 'SCCM_LOGS' -Confirm:$false | Out-Null

    foreach ($folder in @('boot', 'EFI')) {
        $src = Join-Path $sourceRoot $folder
        if (Test-Path $src) {
            Copy-Item -Path $src -Destination (Join-Path $targetRoot $folder) -Recurse -Force
        }
    }
    foreach ($file in @('bootmgr', 'bootmgr.efi')) {
        $src = Join-Path $sourceRoot $file
        if (Test-Path $src) {
            Copy-Item -Path $src -Destination (Join-Path $targetRoot $file) -Force
        }
    }

    $targetSources = Join-Path $targetRoot 'sources'
    New-Item -ItemType Directory -Path $targetSources -Force | Out-Null
    Copy-Item -Path $workWim -Destination (Join-Path $targetSources 'boot.wim') -Force

    # Add marker file and backup copy of script on root
    New-Item -ItemType File -Path (Join-Path $targetRoot 'SCCM_LOG_USB.tag') -Force | Out-Null
    Copy-Item -Path $collectorCmd -Destination (Join-Path $targetRoot 'Collect-SCCMLogs.cmd') -Force

    Write-Host ""
    Write-Host "=====================================================" -ForegroundColor Green
    Write-Host "  SUCCESS! Zero-F8 Log Collector USB is ready on $targetRoot" -ForegroundColor Green
    Write-Host "  Boot any failed PC to this USB - logs auto-save to:" -ForegroundColor Green
    Write-Host "    ${targetRoot}CollectedLogs\<Serial>_<Date>_<Time>\" -ForegroundColor Green
    Write-Host "=====================================================" -ForegroundColor Green
    Write-Host ""
}
catch {
    Write-Host "`n[ERROR] $($_.Exception.Message)" -ForegroundColor Red
    if ($mounted) {
        Write-Host "Attempting to discard mounted image cleanly..." -ForegroundColor Yellow
        & dism.exe /Unmount-Image /MountDir:"$mountDir" /Discard | Out-Null
    }
    Pause
    exit 1
}
finally {
    if (Test-Path $workDir) {
        Remove-Item -Path $workDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Pause
