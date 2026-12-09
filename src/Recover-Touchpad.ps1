<#
.SYNOPSIS
  Detects and recovers the I2C HID touchpad chain:  GPIO controller -> I2C controller -> I2C HID touchpad.

.DESCRIPTION
  Modes:
    Status  - print the current state only. Changes nothing. No admin needed.
    Check   - repair only if something is visibly broken (GPIO error / touchpad missing / touchpad error).
    Resume  - like Check, and also re-initialise the touchpad (covers "present but not responding").
    Force   - same as Resume; used by the Ctrl+Alt+T shortcut.

  Every run except Status is logged to %ProgramData%\TouchpadFix\recover.log, including the
  state found BEFORE any repair, so the log is also a failure history.

  Exit codes: 0 = touchpad OK, 1 = not admin, 2 = not recoverable in software (full power-off needed).

.EXAMPLE
  .\Recover-Touchpad.ps1 -Mode Status
#>
[CmdletBinding()]
param(
    [ValidateSet('Status','Check','Resume','Force')]
    [string]$Mode = 'Check',
    [int]$SettleSeconds = 0,
    [switch]$Pause
)

$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot 'TouchpadFix.Common.ps1')

$LogDir = Join-Path $env:ProgramData 'TouchpadFix'
$Log    = Join-Path $LogDir 'recover.log'

function Write-Log([string]$Message) {
    $line = '{0:yyyy-MM-dd HH:mm:ss} [{1}] {2}' -f (Get-Date), $Mode, $Message
    Write-Output $line
    if ($Mode -eq 'Status' -or -not (Test-IsAdmin)) { return }
    try {
        if (-not (Test-Path $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
        if ((Test-Path $Log) -and ((Get-Item $Log).Length -gt 1MB)) { Move-Item $Log "$Log.old" -Force }
        Add-Content -Path $Log -Value $line
    } catch { }
}

function Restart-Dev([string]$Id) {
    $out = & pnputil.exe /restart-device "$Id" 2>&1
    $rc  = $LASTEXITCODE
    $ok  = Test-RestartExitCode $rc
    $msg = if ($rc -eq 3010) { 'ok (reboot required to finish)' } elseif ($ok) { 'ok' } else { "FAILED ($rc) " + (($out | Select-Object -Last 1) -join '') }
    Write-Log ('  restart {0}: {1}' -f $Id, $msg)
    return $ok
}

if ($SettleSeconds -gt 0) { Start-Sleep -Seconds $SettleSeconds }

$gpios = @(Get-GpioControllers)
$tp    = Get-Touchpad
foreach ($g in $gpios) { Write-Log ('before: GPIO = ' + (Format-Device $g)) }
if (-not $gpios) { Write-Log 'before: GPIO = none found' }
Write-Log ('before: TOUCHPAD = ' + (Format-Device $tp))

if ($Mode -eq 'Status') { if ($Pause) { Read-Host 'Press Enter to close' | Out-Null }; exit 0 }
if (-not (Test-IsAdmin)) { Write-Log 'ERROR: must run as administrator (or as the installed SYSTEM task).'; exit 1 }

# Repair loop: the decision is made by Get-NextRepairStep (pure, unit tested); each action runs at most once.
#   RestartGpio     - failed GPIO controller (e.g. Code 43) leaves the touchpad without its interrupt line
#   RestartI2c      - touchpad missing: restart its I2C controller and rescan so ACPI enumerates it again
#   RestartTouchpad - touchpad in error, or a Resume/Force run: fresh HID reset + power-on
$done = @()
for ($i = 0; $i -lt 4; $i++) {
    $parent = if ($tp) { Get-DevProp $tp.InstanceId 'DEVPKEY_Device_Parent' } else { $null }
    $step = Get-NextRepairStep -Gpios $gpios -Touchpad $tp -I2cControllers @(Get-I2cControllers) `
                               -TouchpadParent $parent -Mode $Mode -Done $done
    if ($step.Action -eq 'Done') { break }
    Write-Log ("{0} -> {1} ({2})" -f $step.Action, ($step.Targets -join ', '), $step.Reason)
    foreach ($t in $step.Targets) { Restart-Dev $t | Out-Null }
    if ($step.Action -eq 'RestartI2c') { & pnputil.exe /scan-devices | Out-Null; Start-Sleep -Seconds 3 } else { Start-Sleep -Seconds 2 }
    $done += $step.Action
    $gpios = @(Get-GpioControllers)
    $tp    = Get-Touchpad
}

foreach ($g in $gpios) { Write-Log ('after:  GPIO = ' + (Format-Device $g)) }
Write-Log ('after:  TOUCHPAD = ' + (Format-Device $tp))

$code = 0
if (-not $tp -or -not $tp.Present -or $tp.Status -ne 'OK') {
    Write-Log 'RESULT: touchpad NOT recoverable in software. Do a full power-off: shutdown /s /full /t 0, unplug AC, hold power 15-20 s.'
    $code = 2
} else {
    Write-Log 'RESULT: touchpad OK'
}
if ($Pause) { Start-Sleep -Seconds 3 }
exit $code
