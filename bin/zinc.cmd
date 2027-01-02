@echo off
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0zinc.ps1" %*
exit /b %errorlevel%
