@echo off
rem Windows Touchpad Sleep Fix - double-click to uninstall and restore your original settings.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\Uninstall-TouchpadFix.ps1"
