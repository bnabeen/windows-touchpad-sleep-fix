@echo off
rem Windows Touchpad Sleep Fix - read-only check. Changes nothing, no admin needed.
rem Saves a shareable report (no serial / user / computer name) to your Desktop.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\Diagnose-Touchpad.ps1" -OutFile "%USERPROFILE%\Desktop\touchpad-report.md"
pause
