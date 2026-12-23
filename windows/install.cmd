@echo off
rem Runs the installer even when script execution is disabled.
setlocal
rem PowerShell 7 passes its module path on, which breaks Windows PowerShell.
set "PSModulePath="
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
