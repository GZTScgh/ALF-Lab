@echo off
rem Version: ALF Lab Builder 2.2.02
powershell.exe -NoProfile -STA -File "%~dp0ALFGuestConsole.ps1" -Role Node
if errorlevel 1 pause
