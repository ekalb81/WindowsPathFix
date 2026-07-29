@echo off
setlocal DisableDelayedExpansion
echo Windows PATH Repair Tool
echo Opening an elevated preview. No PATH changes will be made unless you rerun with -Apply.
set "repair_script=%~dp0Windows-Path-Repair-Full.ps1"
if not exist "%repair_script%" (
    echo ERROR: Canonical repair script was not found.
    exit /b 1
)
PowerShell -NoProfile -Command "$scriptPath = $args[0]; $arguments = '-NoProfile -NoExit -File \"{0}\"' -f $scriptPath; Start-Process -FilePath 'PowerShell.exe' -Verb RunAs -ArgumentList $arguments" "%repair_script%"
endlocal
