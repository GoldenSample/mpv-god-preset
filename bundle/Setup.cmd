@echo off
rem Free Envy: optional shortcuts and "Open with". The player works without this.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup\setup.ps1" %*
echo.
pause
