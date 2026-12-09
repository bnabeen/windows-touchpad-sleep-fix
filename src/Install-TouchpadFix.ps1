<#
.SYNOPSIS
  Installs Windows Touchpad Sleep Fix.

.DESCRIPTION
  1. Backs up every setting it changes (JSON + .reg export) and tries to create a restore point.
  2. Turns OFF "Allow the computer to turn off this device to save power" for the I2C HID touchpad ONLY.
  3. Installs the recovery script to "C:\Program Files\TouchpadFix" (admin-write only).
  4. Registers two SYSTEM scheduled tasks (folder \TouchpadFix\):
       TouchpadFix-Resume : on every resume from sleep/hibernate -> re-initialise the touchpad chain.
       TouchpadFix-Check  : at boot and at every unlock          -> repair only if something is broken.
  5. Adds a Start Menu shortcut "Fix Touchpad" with hotkey Ctrl+Alt+T (asks for admin via UAC).

.PARAMETER DisableFastStartup
  Also turns off Fast Startup so "Shut down" fully resets the hardware. Hibernate stays available.
  Recommended only if failures continue after installing without it.

.PARAMETER NoPowerFix
  Skip step 2 and install only the automatic recovery.

.NOTES
  Undo everything with Uninstall-TouchpadFix.ps1 (or Uninstall.cmd).
#>
[CmdletBinding()]
param(
    [switch]$DisableFastStartup,
    [switch]$NoPowerFix,
    [switch]$Quiet      # no 'Press Enter' prompts (used by tests and scripted installs)
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'TouchpadFix.Common.ps1')

if (-not (Test-IsAdmin)) {
    $argList = @('-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$PSCommandPath`"")
    if ($DisableFastStartup) { $argList += '-DisableFastStartup' }
    if ($NoPowerFix)         { $argList += '-NoPowerFix' }
    if ($Quiet)              { $argList += '-Quiet' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit
}

$AppDir   = Join-Path $env:ProgramFiles 'TouchpadFix'
$DataDir  = Join-Path $env:ProgramData  'TouchpadFix'
$BackDir  = Join-Path $DataDir 'backup'
$Recover  = Join-Path $AppDir 'Recover-Touchpad.ps1'
$Shortcut = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Fix Touchpad.lnk'
$powerKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
$Stamp    = Get-Date -Format 'yyyyMMdd-HHmmss'

function Say([string]$m, [string]$c = 'Gray') { Write-Host $m -ForegroundColor $c }
function Stop-Install([string]$m) { Say $m Red; if (-not $Quiet) { Read-Host 'Press Enter to close' | Out-Null }; exit 2 }

Say "=== Windows Touchpad Sleep Fix $script:TouchpadFixVersion - install ===" Cyan

# --- prerequisites -----------------------------------------------------------
$build = [int](Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').CurrentBuild
if ($build -lt 19041) { Stop-Install "Windows 10 2004 (build 19041) or newer is required (pnputil /restart-device). This is build $build." }

$tp = Get-Touchpad
if (-not $tp) {
    Stop-Install 'No I2C HID touchpad (PNP0C50) was found. This fix only applies to I2C touchpads; run Diagnose.cmd for details.'
}
if (-not $tp.Present) {
    Stop-Install "The touchpad ($($tp.InstanceId)) is not present right now. Do a full shutdown (shutdown /s /full /t 0), start again, then re-run the installer."
}
Say "Touchpad: $($tp.FriendlyName)  [$($tp.InstanceId)]"
New-Item -ItemType Directory -Path $AppDir, $DataDir, $BackDir -Force | Out-Null

# --- 1. backup -----------------------------------------------------------------
$wmi = Get-AllowTurnOff $tp.InstanceId
$backup = [ordered]@{
    Version            = $script:TouchpadFixVersion
    Created            = (Get-Date).ToString('s')
    TouchpadInstanceId = $tp.InstanceId
    AllowTurnOffBefore = if ($wmi) { [bool]$wmi.Enable } else { $null }
    PowerFixApplied    = $false
    HiberbootBefore    = (Get-ItemProperty $powerKey -ErrorAction SilentlyContinue).HiberbootEnabled
    FastStartupChanged = $false
}
& reg.exe export "HKLM\SYSTEM\CurrentControlSet\Enum\$($tp.InstanceId)\Device Parameters" (Join-Path $BackDir "touchpad-device-parameters-$Stamp.reg") /y | Out-Null
& reg.exe export 'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Power' (Join-Path $BackDir "power-$Stamp.reg") /y | Out-Null
Say "Backup written to $BackDir"

try {
    Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue
    Checkpoint-Computer -Description 'Before Touchpad Sleep Fix' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
    Say 'Restore point created.' Green
} catch { Say "Restore point skipped ($($_.Exception.Message.Trim())). Windows allows one per 24 h." Yellow }

# --- 2. power fix (touchpad only) ---------------------------------------------
if (-not $NoPowerFix) {
    if ($wmi) {
        if ($wmi.Enable) { Set-CimInstance -InputObject $wmi -Property @{ Enable = $false }; Say 'Touchpad power saving: turned OFF (was ON).' Green }
        else             { Say 'Touchpad power saving: already OFF.' }
        $backup.PowerFixApplied = $true
    } else { Say 'This touchpad exposes no "allow turn off" setting; skipped.' Yellow }
}

# --- optional: Fast Startup ------------------------------------------------------
if ($DisableFastStartup) {
    Set-ItemProperty -Path $powerKey -Name HiberbootEnabled -Value 0 -Type DWord
    $backup.FastStartupChanged = $true
    Say 'Fast Startup: turned OFF (hibernate still available).' Green
}

# On reinstall keep the ORIGINAL "before" values so uninstall restores the true original state.
$jsonPath = Join-Path $BackDir 'settings.json'
if (Test-Path $jsonPath) {
    $old = Get-Content $jsonPath -Raw | ConvertFrom-Json
    if ($null -ne $old.AllowTurnOffBefore) { $backup.AllowTurnOffBefore = $old.AllowTurnOffBefore }
    if ($null -ne $old.HiberbootBefore)    { $backup.HiberbootBefore    = $old.HiberbootBefore }
    if ($old.PowerFixApplied)              { $backup.PowerFixApplied    = $true }
    if ($old.FastStartupChanged)           { $backup.FastStartupChanged = $true }
}
$backup | ConvertTo-Json | Set-Content -Path $jsonPath -Encoding UTF8

# --- 3. install scripts ------------------------------------------------------------
foreach ($f in 'TouchpadFix.Common.ps1','Recover-Touchpad.ps1','Uninstall-TouchpadFix.ps1','Diagnose-Touchpad.ps1') {
    Copy-Item (Join-Path $PSScriptRoot $f) (Join-Path $AppDir $f) -Force
}
Say "Scripts installed to $AppDir"

# --- 4. scheduled tasks ---------------------------------------------------------------
$ps        = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
               -ExecutionTimeLimit (New-TimeSpan -Minutes 3) -MultipleInstances IgnoreNew -StartWhenAvailable

$resume = New-CimInstance -CimClass (Get-CimClass -Namespace Root/Microsoft/Windows/TaskScheduler -ClassName MSFT_TaskEventTrigger) -ClientOnly
$resume.Enabled = $true
$resume.Subscription = "<QueryList><Query Id=`"0`" Path=`"System`"><Select Path=`"System`">*[System[Provider[@Name='Microsoft-Windows-Kernel-Power'] and (EventID=107)]]</Select></Query></QueryList>"
$actResume = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Recover`" -Mode Resume -SettleSeconds 4"
Register-ScheduledTask -TaskName 'TouchpadFix-Resume' -TaskPath '\TouchpadFix\' -Action $actResume -Trigger $resume `
    -Principal $principal -Settings $settings -Description 'Re-initialise the I2C touchpad chain after resume from sleep.' -Force | Out-Null

$unlock = New-CimInstance -CimClass (Get-CimClass -Namespace Root/Microsoft/Windows/TaskScheduler -ClassName MSFT_TaskSessionStateChangeTrigger) -ClientOnly
$unlock.Enabled = $true
$unlock.StateChange = 8   # TASK_SESSION_UNLOCK
$boot = New-ScheduledTaskTrigger -AtStartup
$boot.Delay = 'PT30S'
$actCheck = New-ScheduledTaskAction -Execute $ps -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$Recover`" -Mode Check -SettleSeconds 3"
Register-ScheduledTask -TaskName 'TouchpadFix-Check' -TaskPath '\TouchpadFix\' -Action $actCheck -Trigger @($boot, $unlock) `
    -Principal $principal -Settings $settings -Description 'Repair the touchpad chain at boot and unlock if it is broken.' -Force | Out-Null
Say 'Scheduled tasks registered: \TouchpadFix\TouchpadFix-Resume, \TouchpadFix\TouchpadFix-Check' Green

# --- 5. manual hotkey shortcut (Ctrl+Alt+T, runs elevated) ----------------------------
$lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($Shortcut)
$lnk.TargetPath   = $ps
$lnk.Arguments    = "-NoProfile -ExecutionPolicy Bypass -File `"$Recover`" -Mode Force -Pause"
$lnk.Hotkey       = 'CTRL+ALT+T'
$lnk.Description  = 'Re-initialise the touchpad (asks for admin)'
$lnk.IconLocation = "$env:SystemRoot\System32\main.cpl,0"
$lnk.Save()
$bytes = [IO.File]::ReadAllBytes($Shortcut); $bytes[0x15] = $bytes[0x15] -bor 0x20   # LinkFlags.RunAsUser
[IO.File]::WriteAllBytes($Shortcut, $bytes)
Say "Start Menu shortcut 'Fix Touchpad' created (hotkey Ctrl+Alt+T)." Green

# --- verify --------------------------------------------------------------------------------
Say "`n--- Verification ---" Cyan
$wmi2 = Get-AllowTurnOff $tp.InstanceId
Say ("Touchpad 'allow turn off' now: " + $(if ($wmi2) { $wmi2.Enable } else { 'n/a' }))
Say ('Fast Startup (HiberbootEnabled): ' + (Get-ItemProperty $powerKey).HiberbootEnabled)
Get-ScheduledTask -TaskPath '\TouchpadFix\' | ForEach-Object { Say ('Task {0}: {1}' -f $_.TaskName, $_.State) }
& $ps -NoProfile -ExecutionPolicy Bypass -File $Recover -Mode Status | ForEach-Object { Say $_ }
Say "`nInstalled. Log: $DataDir\recover.log   Uninstall: $AppDir\Uninstall-TouchpadFix.ps1" Cyan
if (-not $Quiet) { Read-Host 'Press Enter to close' | Out-Null }
exit 0
