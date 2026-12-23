@echo off
rem Double-click this file.
call "%~dp0windows\install.cmd" -Uninstall
set "result=%errorlevel%"
echo.
if not "%result%"=="0" echo Uninstall failed. Copy the text above when you report it.
pause
exit /b %result%
