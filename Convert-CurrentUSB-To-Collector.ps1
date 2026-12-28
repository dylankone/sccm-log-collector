<#
.SYNOPSIS
    Converts the plugged-in SCCM bootable USB (default D:\) IN-PLACE into a
    zero-F8 automated SCCM Log Collector USB without formatting it.

    - Backs up the original boot.wim to .\backup\boot.wim.sccm_bak first
    - Injects Collect-SCCMLogs.cmd into boot.wim so it auto-runs on boot
    - Adds SCCM_LOG_USB.tag and Collect-SCCMLogs.cmd to the USB root
    - Keeps all existing storage/network drivers and boot files intact

.NOTES
    Run as Administrator (or double-click Run-Convert-Kingston.cmd).
#>

$ErrorActionPreference = 'Stop'

# Ensure elevated
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "[ERROR] Please run this script as Administrator." -ForegroundColor Red
    Pause
    exit 1
}

$scriptDir    = Split-Path -Parent $MyInvocation.MyCommand.Path
$collectorCmd = Join-Path $scriptDir 'Collect-SCCMLogs.cmd'
if (-not (Test-Path $collectorCmd)) {
    Write-Host "[ERROR] Collect-SCCMLogs.cmd not found in: $scriptDir" -ForegroundColor Red
    Pause
    exit 1
}

Write-Host ""
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  In-Place SCCM Zero-F8 Log Collector Converter" -ForegroundColor Cyan
Write-Host "  (No format needed - backs up original boot.wim first)" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host ""

# Show removable USB drives
$usbVolumes = Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Removable' }
if (-not $usbVolumes) {
    Write-Host "[ERROR] No removable USB drive detected. Plug in the USB and try again." -ForegroundColor Red
    Pause
    exit 1
}
$usbVolumes | Select-Object DriveLetter, FileSystemLabel, FileSystem, @{N='SizeGB';E={[math]::Round($_.Size/1GB,2)}} | Format-Table -AutoSize

$targetLetter = Read-Host "Enter USB drive letter to convert IN-PLACE (default: D)"
if ([string]::IsNullOrWhiteSpace($targetLetter)) { $targetLetter = 'D' }
$targetLetter = $targetLetter.Trim().TrimEnd(':','\').ToUpper()

if ($targetLetter -eq 'C' -or $targetLetter.Length -ne 1) {
    Write-Host "[ERROR] Invalid drive letter." -ForegroundColor Red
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
$targetWim  = Join-Path $targetRoot 'sources\boot.wim'
if (-not (Test-Path $targetWim)) {
    Write-Host "[ERROR] Could not find $targetWim" -ForegroundColor Red
    Pause
    exit 1
}

Write-Host ""
Write-Host "Target USB: ${targetRoot} ($($targetVol.FileSystemLabel), $([math]::Round($targetVol.Size/1GB,2)) GB)" -ForegroundColor Yellow
Write-Host "This will update ${targetWim} so booting this USB automatically" -ForegroundColor Yellow
Write-Host "runs Collect-SCCMLogs.cmd (no F8 needed, no formatting)." -ForegroundColor Yellow
Write-Host "Original boot.wim will be backed up to:" -ForegroundColor Green
$backupDir = Join-Path $scriptDir 'backup'
$backupWim = Join-Path $backupDir ("boot_${targetLetter}_" + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.wim.bak')
Write-Host "  $backupWim" -ForegroundColor Green
Write-Host ""

$confirm = Read-Host "Type YES to continue"
if ($confirm -cne 'YES') {
    Write-Host "Cancelled."
    exit 0
}

$workDir  = Join-Path $env:TEMP ("SCCM_LogCollector_InPlace_" + (Get-Date -Format 'yyyyMMdd_HHmmss'))
$mountDir = Join-Path $workDir 'mount'
$workWim  = Join-Path $workDir 'boot.wim'
New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
New-Item -ItemType Directory -Path $mountDir  -Force | Out-Null

$mounted = $false
try {
    Write-Host "`n[1/5] Backing up original boot.wim..." -ForegroundColor Cyan
    Copy-Item -Path $targetWim -Destination $backupWim -Force
    Copy-Item -Path $targetWim -Destination $workWim   -Force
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

    Write-Host "[5/5] Updating $targetWim and adding marker file..." -ForegroundColor Cyan
    Set-ItemProperty -Path $targetWim -Name IsReadOnly -Value $false -ErrorAction SilentlyContinue
    Copy-Item -Path $workWim -Destination $targetWim -Force
    New-Item -ItemType File -Path (Join-Path $targetRoot 'SCCM_LOG_USB.tag') -Force | Out-Null
    Copy-Item -Path $collectorCmd -Destination (Join-Path $targetRoot 'Collect-SCCMLogs.cmd') -Force

    Write-Host ""
    Write-Host "==========================================================" -ForegroundColor Green
    Write-Host "  SUCCESS! $targetRoot is now a Zero-F8 Log Collector USB" -ForegroundColor Green
    Write-Host "  Power down the failed PC, boot to this USB, and logs" -ForegroundColor Green
    Write-Host "  will automatically copy to:" -ForegroundColor Green
    Write-Host "    ${targetRoot}CollectedLogs\<Serial>_<Date>_<Time>\" -ForegroundColor Green
    Write-Host "  Backup of original boot.wim:" -ForegroundColor Green
    Write-Host "    $backupWim" -ForegroundColor Green
    Write-Host "==========================================================" -ForegroundColor Green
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
