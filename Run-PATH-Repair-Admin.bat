@echo off
setlocal DisableDelayedExpansion
echo Windows PATH Repair Tool
echo Opening an elevated preview. No PATH changes will be made unless you rerun with -Apply.
set "repair_script=%~dp0Windows-Path-Repair-Full.ps1"
set "launcher_script=%~dp0Start-PATH-Repair-Elevated.ps1"
if not exist "%repair_script%" (
    echo ERROR: Canonical repair script was not found.
    exit /b 1
)
if not exist "%launcher_script%" (
    echo ERROR: Elevation launcher script was not found.
    exit /b 1
)
PowerShell -NoProfile -ExecutionPolicy Bypass -File "%launcher_script%" -ScriptPath "%repair_script%"
set "launch_exit=%ERRORLEVEL%"
if not "%launch_exit%"=="0" (
    echo ERROR: The elevated preview could not be started.
)
endlocal & exit /b %launch_exit%
