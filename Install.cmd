@echo off
rem Windows Touchpad Sleep Fix - double-click to install (Windows asks for administrator permission).
rem Optional, from a terminal:   Install.cmd -DisableFastStartup     or     Install.cmd -NoPowerFix
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\Install-TouchpadFix.ps1" %*
