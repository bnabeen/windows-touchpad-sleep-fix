<#
.SYNOPSIS
  Full install / run / uninstall / reinstall cycle on a REAL machine. Run as administrator.

.DESCRIPTION
  Uses the scripts in ..\src. Every step is checked and reported PASS/FAIL.
  The machine ends in the INSTALLED state (fix active), with the original "before" values still in the backup.

  Side effects while it runs (all reverted or intended):
    - the touchpad is re-initialised a few times (it pauses for ~2 s each time)
    - Fast Startup is turned off and back to its original value during the -DisableFastStartup round-trip
  Needs an I2C HID touchpad that is working when the test starts.

  Results: tests\results\integration-<timestamp>.txt (contains device IDs only, no personal data).
#>
[CmdletBinding()] param()
$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$src  = Join-Path (Split-Path -Parent $here) 'src'
. (Join-Path $src 'TouchpadFix.Common.ps1')

if (-not (Test-IsAdmin)) { Write-Host 'Run this from an ADMINISTRATOR PowerShell.' -ForegroundColor Red; exit 1 }

$ps       = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
$AppDir   = Join-Path $env:ProgramFiles 'TouchpadFix'
$DataDir  = Join-Path $env:ProgramData 'TouchpadFix'
$Log      = Join-Path $DataDir 'recover.log'
$Shortcut = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Fix Touchpad.lnk'
$powerKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power'
$resDir   = Join-Path $here 'results'; New-Item -ItemType Directory $resDir -Force | Out-Null
$resFile  = Join-Path $resDir ('integration-{0:yyyyMMdd-HHmmss}.txt' -f (Get-Date))
$results  = New-Object System.Collections.Generic.List[object]

function Out-Res([string]$s, [string]$c = 'Gray') { Write-Host $s -ForegroundColor $c; Add-Content $resFile $s }
function Check([string]$Name, [scriptblock]$Test) {
    $ok = $false; $detail = ''
    try { $r = & $Test; $ok = [bool]$r; if ($r -isnot [bool]) { $detail = "$r" } } catch { $detail = $_.Exception.Message }
    $results.Add([pscustomobject]@{ Name = $Name; Passed = $ok })
    Out-Res ('  [{0}] {1}{2}' -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $Name, $(if ($detail -and -not $ok) { "  ($detail)" })) $(if ($ok) { 'Green' } else { 'Red' })
}
function Step([string]$s) { Out-Res "`n== $s ==" Cyan }
function Get-Tp { $script:TouchpadIdCache = $null; Get-Touchpad }
function Get-Allow { $w = Get-AllowTurnOff (Get-Tp).InstanceId; if ($w) { [bool]$w.Enable } else { $null } }
function Get-Hiber { (Get-ItemProperty $powerKey).HiberbootEnabled }
function Get-LogLength { if (Test-Path $Log) { (Get-Item $Log).Length } else { 0 } }
function Invoke-Script([string]$Name, [string[]]$ScriptArgs) {
    & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $src $Name) @ScriptArgs *> $null
    $LASTEXITCODE
}
function Invoke-TaskAndWait([string]$TaskName) {
    $before = (Get-ScheduledTaskInfo -TaskPath '\TouchpadFix\' -TaskName $TaskName).LastRunTime
    Start-ScheduledTask -TaskPath '\TouchpadFix\' -TaskName $TaskName
    $deadline = (Get-Date).AddSeconds(90)
    do {
        Start-Sleep -Seconds 2
        $t = Get-ScheduledTask -TaskPath '\TouchpadFix\' -TaskName $TaskName
        $i = $t | Get-ScheduledTaskInfo
    } while (((Get-Date) -lt $deadline) -and ($t.State -eq 'Running' -or $i.LastRunTime -eq $before))
    $i.LastTaskResult
}
function Test-Installed {
    Check 'both scheduled tasks exist and are Ready' {
        $t = @(Get-ScheduledTask -TaskPath '\TouchpadFix\' -ErrorAction SilentlyContinue)
        $t.Count -eq 2 -and -not ($t | Where-Object State -ne 'Ready')
    }
    Check 'tasks run as SYSTEM with highest privileges' {
        -not (Get-ScheduledTask -TaskPath '\TouchpadFix\' | Where-Object { $_.Principal.UserId -ne 'SYSTEM' -or $_.Principal.RunLevel -ne 'Highest' })
    }
    Check 'Resume task: 1 event trigger on Kernel-Power 107' {
        $tr = @((Get-ScheduledTask -TaskPath '\TouchpadFix\' -TaskName 'TouchpadFix-Resume').Triggers)
        $tr.Count -eq 1 -and $tr[0].Subscription -match 'EventID=107' -and $tr[0].Subscription -match 'Kernel-Power'
    }
    Check 'Check task: boot + unlock triggers' {
        @((Get-ScheduledTask -TaskPath '\TouchpadFix\' -TaskName 'TouchpadFix-Check').Triggers).Count -eq 2
    }
    Check 'task actions point at the installed script in Program Files' {
        -not (Get-ScheduledTask -TaskPath '\TouchpadFix\' | Where-Object { $_.Actions[0].Arguments -notlike "*$AppDir\Recover-Touchpad.ps1*" })
    }
    Check 'all 4 scripts installed to Program Files' {
        -not ('TouchpadFix.Common.ps1','Recover-Touchpad.ps1','Uninstall-TouchpadFix.ps1','Diagnose-Touchpad.ps1' | Where-Object { -not (Test-Path (Join-Path $AppDir $_)) })
    }
    Check 'Program Files folder is not writable by standard users' {
        $acl = Get-Acl $AppDir
        -not ($acl.Access | Where-Object { $_.IdentityReference -match 'Users|Everyone|Authenticated' -and
              $_.AccessControlType -eq 'Allow' -and $_.FileSystemRights.ToString() -match 'Write|Modify|FullControl' })
    }
    Check 'shortcut exists with hotkey Ctrl+Alt+T and Run-as-admin flag' {
        (Test-Path $Shortcut) -and
        ((New-Object -ComObject WScript.Shell).CreateShortcut($Shortcut).Hotkey -match 'Ctrl\+T|CTRL\+ALT\+T|Alt\+Ctrl\+T') -and
        (([IO.File]::ReadAllBytes($Shortcut)[0x15] -band 0x20) -ne 0)
    }
    Check 'touchpad power saving is OFF' { (Get-Allow) -eq $false }
    Check 'backup settings.json exists' { Test-Path (Join-Path $DataDir 'backup\settings.json') }
}

# ------------------------------------------------------------------------------------------------
Out-Res ("Windows Touchpad Sleep Fix {0} - integration test  {1:yyyy-MM-dd HH:mm}" -f $script:TouchpadFixVersion, (Get-Date)) Cyan
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
Out-Res ("Model: {0}   Windows build {1}.{2}" -f (Get-CimInstance Win32_ComputerSystemProduct).Version, $cv.CurrentBuild, $cv.UBR)

Step '0. Preconditions'
$tp0 = Get-Tp
Check 'an I2C HID touchpad is present and OK' { $tp0 -and $tp0.Present -and $tp0.Status -eq 'OK' }
if (-not ($tp0 -and $tp0.Present -and $tp0.Status -eq 'OK')) { Out-Res 'Touchpad not working - restart the laptop and run again.' Red; exit 2 }
$hiber0 = Get-Hiber
$wasInstalled = Test-Path (Join-Path $DataDir 'backup\settings.json')
$origAllow = if ($wasInstalled) { (Get-Content (Join-Path $DataDir 'backup\settings.json') -Raw | ConvertFrom-Json).AllowTurnOffBefore } else { Get-Allow }
Out-Res "  touchpad=$($tp0.InstanceId)  originalAllowTurnOff=$origAllow  FastStartup=$hiber0  previouslyInstalled=$wasInstalled"

Step '1. Install (upgrade over an existing install if present)'
Check 'installer exits 0' { (Invoke-Script 'Install-TouchpadFix.ps1' @('-Quiet')) -eq 0 }
Test-Installed
Check 'Fast Startup unchanged by default install' { (Get-Hiber) -eq $hiber0 }

Step '2. Recovery script, run directly'
$l0 = Get-LogLength
Check 'Recover -Mode Check exits 0 (touchpad OK)' {
    & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $AppDir 'Recover-Touchpad.ps1') -Mode Check *> $null
    $LASTEXITCODE -eq 0
}
Check 'Recover -Mode Force exits 0 and touchpad is OK afterwards' {
    & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $AppDir 'Recover-Touchpad.ps1') -Mode Force *> $null
    $rc = $LASTEXITCODE; $t = Get-Tp; ($rc -eq 0) -and $t.Present -and $t.Status -eq 'OK'
}
Check 'runs were written to the log' { (Get-LogLength) -gt $l0 }
Check 'log shows a successful touchpad restart' { (Get-Content $Log -Tail 30) -match 'RestartTouchpad' -and (Get-Content $Log -Tail 30) -match 'restart .*: ok' }

Step '3. Scheduled tasks, triggered for real (as SYSTEM)'
Check 'TouchpadFix-Resume task runs and returns 0' { (Invoke-TaskAndWait 'TouchpadFix-Resume') -eq 0 }
Check 'Resume run logged RESULT: touchpad OK' { (Get-Content $Log -Tail 15) -match '\[Resume\] RESULT: touchpad OK' }
Check 'TouchpadFix-Check task runs and returns 0' { (Invoke-TaskAndWait 'TouchpadFix-Check') -eq 0 }
Check 'Check run logged RESULT: touchpad OK' { (Get-Content $Log -Tail 15) -match '\[Check\] RESULT: touchpad OK' }
Check 'touchpad still present and OK' { $t = Get-Tp; $t.Present -and $t.Status -eq 'OK' }

Step '4. Uninstall restores the original state'
Check 'uninstaller exits 0' { (Invoke-Script 'Uninstall-TouchpadFix.ps1' @('-Quiet')) -eq 0 }
Check 'scheduled tasks removed' { -not (Get-ScheduledTask -TaskPath '\TouchpadFix\' -ErrorAction SilentlyContinue) }
Check 'shortcut removed' { -not (Test-Path $Shortcut) }
Check 'Program Files folder removed' { -not (Test-Path $AppDir) }
Check "touchpad power saving restored to original ($origAllow)" { (Get-Allow) -eq [bool]$origAllow }
Check 'Fast Startup unchanged' { (Get-Hiber) -eq $hiber0 }
Check 'logs and backups kept' { Test-Path (Join-Path $DataDir 'backup') }

Step '5. Fast Startup option round-trip'
Check 'install -DisableFastStartup exits 0' { (Invoke-Script 'Install-TouchpadFix.ps1' @('-Quiet','-DisableFastStartup')) -eq 0 }
Check 'Fast Startup is OFF' { (Get-Hiber) -eq 0 }
Check 'uninstall exits 0' { (Invoke-Script 'Uninstall-TouchpadFix.ps1' @('-Quiet')) -eq 0 }
Check "Fast Startup restored to original ($hiber0)" { (Get-Hiber) -eq $hiber0 }
Check "touchpad power saving restored to original ($origAllow)" { (Get-Allow) -eq [bool]$origAllow }

Step '6. Fresh install (final state)'
Check 'installer exits 0' { (Invoke-Script 'Install-TouchpadFix.ps1' @('-Quiet')) -eq 0 }
Test-Installed
Check 'reinstalling over itself is safe (idempotent)' { (Invoke-Script 'Install-TouchpadFix.ps1' @('-Quiet')) -eq 0 }
Check 'backup still records the ORIGINAL value after reinstall' {
    (Get-Content (Join-Path $DataDir 'backup\settings.json') -Raw | ConvertFrom-Json).AllowTurnOffBefore -eq [bool]$origAllow
}
Check 'touchpad present and OK at the end' { $t = Get-Tp; $t.Present -and $t.Status -eq 'OK' }

$failed = @($results | Where-Object { -not $_.Passed }).Count
Out-Res ("`nRESULT: {0} passed, {1} failed. Fix is installed. Report: {2}" -f ($results.Count - $failed), $failed, $resFile) $(if ($failed) { 'Red' } else { 'Green' })
exit $failed
