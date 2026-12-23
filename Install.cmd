@echo off
rem Double-click this file.
call "%~dp0windows\install.cmd" -InstallPromptIntegration
set "result=%errorlevel%"
echo.
if not "%result%"=="0" echo Installation failed. Copy the text above when you report it.
pause
exit /b %result%
