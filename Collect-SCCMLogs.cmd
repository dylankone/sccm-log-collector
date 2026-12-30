@echo off
setlocal EnableDelayedExpansion
title SCCM / WinPE Log Collector

echo.
echo ===================================================
echo   SCCM / MECM Automated Log Collector
echo ===================================================
echo.

:: Wait briefly for storage controllers and USB drives to settle
ping -n 4 127.0.0.1 >nul

:: 1. Find the collector USB drive by marker file (fallback to script drive if not X:)
set "USB="
for %%D in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do (
    if exist "%%D:\SCCM_LOG_USB.tag" set "USB=%%D:"
)
if not defined USB (
    if /i not "%~d0"=="X:" set "USB=%~d0"
)
if not defined USB (
    echo [ERROR] Could not find USB drive with SCCM_LOG_USB.tag on root.
    echo Plug in the collector USB and re-run this script.
    pause
    exit /b 1
)

:: 2. Build a unique folder name (Offline Computer Name + BIOS Serial + Date/Time)
set "COMPNAME="
if defined OSDComputerName set "COMPNAME=%OSDComputerName%"
if not defined COMPNAME (
    for %%D in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do (
        if not defined COMPNAME if /i not "%%D:"=="%USB%" if exist "%%D:\Windows\System32\config\SYSTEM" (
            reg load HKLM\OFFSYS "%%D:\Windows\System32\config\SYSTEM" >nul 2>&1
            if !errorlevel!==0 (
                for /f "tokens=2*" %%A in ('reg query "HKLM\OFFSYS\ControlSet001\Control\ComputerName\ComputerName" /v ComputerName 2^>nul ^| find /i "ComputerName"') do (
                    if not "%%B"=="" set "COMPNAME=%%B"
                )
                reg unload HKLM\OFFSYS >nul 2>&1
            )
        )
    )
)
if defined COMPNAME (
    set "COMPNAME=!COMPNAME: =_!"
    set "COMPNAME=!COMPNAME:/=-!"
    set "COMPNAME=!COMPNAME:\=-!"
)

set "SERIAL=UNKNOWN"
where wmic >nul 2>&1
if !errorlevel!==0 (
    for /f "skip=1 tokens=*" %%S in ('wmic bios get serialnumber 2^>nul') do (
        for /f "tokens=*" %%T in ("%%S") do (
            if not "%%T"=="" set "SERIAL=%%T"
        )
    )
) else (
    where powershell >nul 2>&1
    if !errorlevel!==0 (
        for /f "usebackq tokens=*" %%S in (`powershell -NoP -C "(Get-CimInstance Win32_BIOS).SerialNumber" 2^>nul`) do (
            if not "%%S"=="" set "SERIAL=%%S"
        )
    )
)
set "SERIAL=%SERIAL: =_%"
set "SERIAL=%SERIAL:/=-%"
set "SERIAL=%SERIAL:\=-%"

set "DT_DATE=%DATE:/=-%"
set "DT_DATE=%DT_DATE: =_%"
set "DT_TIME=%TIME: =0%"
set "DT_TIME=%DT_TIME::=%"
set "DT_TIME=%DT_TIME:.=_%"

if defined COMPNAME (
    set "OUT=%USB%\CollectedLogs\%COMPNAME%_%SERIAL%_%DT_DATE%_%DT_TIME%"
) else (
    set "OUT=%USB%\CollectedLogs\%SERIAL%_%DT_DATE%_%DT_TIME%"
)
mkdir "%OUT%" >nul 2>&1
set "REPORT=%OUT%\_CollectionReport.txt"

echo Collector USB: %USB%
if defined COMPNAME echo Computer Name: %COMPNAME%
echo Serial Number: %SERIAL%
echo Output Folder: %OUT%
echo.

echo Collection Date: %DATE% %TIME% > "%REPORT%"
if defined COMPNAME echo Computer Name:   %COMPNAME% >> "%REPORT%"
echo Serial Number:   %SERIAL% >> "%REPORT%"
echo Output Folder:   %OUT% >> "%REPORT%"
echo. >> "%REPORT%"

:: 3. Record disk/volume layout for troubleshooting context
where diskpart >nul 2>&1
if !errorlevel!==0 (
    echo --- DISKPART VOLUMES --- >> "%REPORT%"
    echo list volume | diskpart >> "%REPORT%" 2>&1
    echo. >> "%REPORT%"
)

:: 4. Check live WinPE RAM disk (X:) first in case run via F8 before reboot
set "FOUND=0"
echo --- SCANNING LIVE WINPE (X:) ---
call :CheckAndCopy "X:\Windows\Temp\SMSTSLog"     "%OUT%\X_Windows_Temp_SMSTSLog"
call :CheckAndCopy "X:\_SMSTaskSequence\Logs"     "%OUT%\X_SMSTaskSequence_Logs"
if defined _SMSTSLogPath (
    call :CheckAndCopy "%_SMSTSLogPath%"          "%OUT%\ENV_SMSTSLogPath"
)

:: 5. Scan all non-X, non-USB drives for SCCM & Windows Setup logs
echo --- SCANNING LOCAL DRIVES ---
for %%D in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do (
    if /i not "%%D:"=="%USB%" if exist "%%D:\" (
        echo Scanning %%D:\ ...
        call :CheckAndCopy "%%D:\_SMSTaskSequence\Logs"        "%OUT%\%%D_SMSTaskSequence_Logs"
        call :CheckAndCopy "%%D:\Windows\CCM\Logs"             "%OUT%\%%D_Windows_CCM_Logs"
        call :CheckAndCopy "%%D:\Windows\Temp\SMSTSLog"        "%OUT%\%%D_Windows_Temp_SMSTSLog"
        call :CheckAndCopy "%%D:\Windows\System32\CCM\Logs"    "%OUT%\%%D_System32_CCM_Logs"
        call :CheckAndCopy "%%D:\Windows\SysWOW64\CCM\Logs"    "%OUT%\%%D_SysWOW64_CCM_Logs"
        call :CheckAndCopy "%%D:\Windows\Panther"              "%OUT%\%%D_Windows_Panther"
        call :CheckAndCopy "%%D:\Windows\Logs\DISM"            "%OUT%\%%D_Windows_Logs_DISM"
        call :CheckAndCopy "%%D:\Windows\Logs\CBS"             "%OUT%\%%D_Windows_Logs_CBS"
        call :CheckAndCopy "%%D:\Windows\Debug"                "%OUT%\%%D_Windows_Debug"
        call :CheckFile    "%%D:\Windows\Inf\setupapi.dev.log" "%OUT%\%%D_Windows_Inf"
        call :CheckFile    "%%D:\smsts.log"                    "%OUT%\%%D_Root"
    )
)

echo.
echo ===================================================
if "%FOUND%"=="0" (
    echo   Done - NO SCCM/Setup logs were found.
    echo   The drive may be BitLocker-locked, blank, or
    echo   missing storage drivers in this WinPE image.
    echo   See report: %REPORT%
) else (
    echo   Done - Copied %FOUND% log location^(s^).
    echo   Saved to: %OUT%
)
echo ===================================================
echo.

:: Prompt user for next action (uses set /p for full WinPE compatibility)
set "ACT=C"
set /p "ACT=[C] Command Prompt  [S] Shutdown  [R] Reboot  (Enter=CMD): "
if /i "%ACT%"=="S" (
    echo Shutting down...
    wpeutil shutdown
    exit /b 0
)
if /i "%ACT%"=="R" (
    echo Rebooting...
    wpeutil reboot
    exit /b 0
)
echo Opening Command Prompt. Type "wpeutil shutdown" when ready.
cmd /k
exit /b 0

:CheckAndCopy
if exist "%~1" (
    echo   [FOUND] %~1
    echo [FOUND] %~1 >> "%REPORT%"
    robocopy "%~1" "%~2" /E /COPY:DAT /R:1 /W:1 /NP /NFL /NDL >> "%REPORT%" 2>&1
    set /a FOUND+=1
)
exit /b

:CheckFile
if exist "%~1" (
    echo   [FOUND] %~1
    echo [FOUND] %~1 >> "%REPORT%"
    if not exist "%~2" mkdir "%~2" >nul 2>&1
    copy /Y "%~1" "%~2\" >nul 2>&1
    set /a FOUND+=1
)
exit /b
