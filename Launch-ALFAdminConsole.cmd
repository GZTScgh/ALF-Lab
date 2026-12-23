@echo off
rem Version: ALF Lab Builder 2.2.09
powershell.exe -NoProfile -STA -File "%~dp0ALFGuestConsole.ps1" -Role Admin
if errorlevel 1 pause
