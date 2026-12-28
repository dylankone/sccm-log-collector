@echo off
:: Double-click launcher that elevates Convert-CurrentUSB-To-Collector.ps1 as Administrator
net session >nul 2>&1
if %errorlevel% neq 0 (
    echo Requesting Administrator privileges...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Convert-CurrentUSB-To-Collector.ps1"
