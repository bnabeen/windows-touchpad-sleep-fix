<#
.SYNOPSIS
  Removes Windows Touchpad Sleep Fix and restores the original settings from its backup.
  Logs and backups in %ProgramData%\TouchpadFix are kept (delete that folder by hand if you want).
#>
[CmdletBinding()] param([switch]$Quiet)
$ErrorActionPreference = 'Continue'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
             [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $argList = @('-NoProfile','-ExecutionPolicy','Bypass','-File',"`"$PSCommandPath`"")
    if ($Quiet) { $argList += '-Quiet' }
    Start-Process powershell.exe -Verb RunAs -ArgumentList $argList
    exit
}

$AppDir   = Join-Path $env:ProgramFiles 'TouchpadFix'
$DataDir  = Join-Path $env:ProgramData  'TouchpadFix'
$jsonPath = Join-Path $DataDir 'backup\settings.json'
$Shortcut = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Fix Touchpad.lnk'
$powerKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
function Say([string]$m, [string]$c = 'Gray') { Write-Host $m -ForegroundColor $c }

Say '=== Windows Touchpad Sleep Fix - uninstall ===' Cyan

Get-ScheduledTask -TaskPath '\TouchpadFix\' -ErrorAction SilentlyContinue | Unregister-ScheduledTask -Confirm:$false
Say 'Scheduled tasks removed.'

if (Test-Path $Shortcut) { Remove-Item $Shortcut -Force; Say 'Shortcut removed.' }

if (Test-Path $jsonPath) {
    $b = Get-Content $jsonPath -Raw | ConvertFrom-Json
    if ($b.PowerFixApplied -and $null -ne $b.AllowTurnOffBefore) {
        $wmi = Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable |
               Where-Object { $_.InstanceName -like "$($b.TouchpadInstanceId)_*" } | Select-Object -First 1
        if ($wmi) {
            Set-CimInstance -InputObject $wmi -Property @{ Enable = [bool]$b.AllowTurnOffBefore }
            Say "Touchpad 'allow turn off' restored to: $($b.AllowTurnOffBefore)" Green
        } else { Say 'Touchpad not present now; power setting not restored. Re-run uninstall when it is present, or import the .reg backup.' Yellow }
    }
    if ($b.FastStartupChanged -and $null -ne $b.HiberbootBefore) {
        Set-ItemProperty -Path $powerKey -Name HiberbootEnabled -Value ([int]$b.HiberbootBefore) -Type DWord
        Say "Fast Startup restored to: $($b.HiberbootBefore)" Green
    }
    Rename-Item $jsonPath ('settings-restored-{0:yyyyMMdd-HHmmss}.json' -f (Get-Date)) -ErrorAction SilentlyContinue
} else { Say 'No backup found; settings left as they are.' Yellow }

if (Test-Path $AppDir) {
    if ($PSCommandPath -like "$AppDir*") {
        Start-Process cmd.exe -ArgumentList "/c timeout /t 2 >nul & rmdir /s /q `"$AppDir`"" -WindowStyle Hidden
    } else { Remove-Item $AppDir -Recurse -Force }
    Say "Removed $AppDir"
}
Say "`nUninstalled. Logs and backups kept in $DataDir" Cyan
if (-not $Quiet) { Read-Host 'Press Enter to close' | Out-Null }
exit 0
