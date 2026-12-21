@echo off
rem Version: ALF Lab Builder 2.2.04
powershell.exe -NoProfile -STA -File "%~dp0ALFGuestConsole.ps1" -Role Node
if errorlevel 1 pause
