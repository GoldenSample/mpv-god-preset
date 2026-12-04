@echo off
rem Free Envy: removes the shortcuts and the "Open with" entry made by Setup.cmd.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup\setup.ps1" -Uninstall
echo.
pause
