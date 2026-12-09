@echo off
rem Windows Touchpad Sleep Fix - current state plus the last 20 log lines. Changes nothing.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\Recover-Touchpad.ps1" -Mode Status
echo.
echo --- last 20 log lines (%ProgramData%\TouchpadFix\recover.log) ---
powershell.exe -NoProfile -Command "$l = Join-Path $env:ProgramData 'TouchpadFix\recover.log'; if (Test-Path $l) { Get-Content $l -Tail 20 } else { 'no log yet (the fix is not installed, or nothing has run yet)' }"
pause
