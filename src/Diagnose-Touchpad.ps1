<#
.SYNOPSIS
  Read-only check: does this PC have the "I2C touchpad dies after sleep/lock" problem, and will this fix apply?

.DESCRIPTION
  Changes nothing. Does not need administrator rights.
  Prints a verdict and, with -OutFile, writes a Markdown report you can paste into a GitHub issue.
  The report contains NO serial number, user name or computer name.

.EXAMPLE
  .\Diagnose-Touchpad.ps1
  .\Diagnose-Touchpad.ps1 -OutFile "$env:USERPROFILE\Desktop\touchpad-report.md"
#>
[CmdletBinding()]
param([string]$OutFile, [int]$Days = 14)

$ErrorActionPreference = 'SilentlyContinue'
. (Join-Path $PSScriptRoot 'TouchpadFix.Common.ps1')

$lines = New-Object System.Collections.Generic.List[string]
function Out-Line([string]$s = '', [string]$c = 'Gray') { Write-Host $s -ForegroundColor $c; $lines.Add($s) }
function Out-Check([string]$label, [string]$value, [string]$level) {
    $mark = @{ ok = '[ OK ]'; warn = '[WARN]'; bad = '[FAIL]'; info = '[INFO]' }[$level]
    $col  = @{ ok = 'Green';  warn = 'Yellow'; bad = 'Red';    info = 'Gray'   }[$level]
    Out-Line ('{0} {1,-34} {2}' -f $mark, $label, $value) $col
}

$cs   = Get-CimInstance Win32_ComputerSystem
$csp  = Get-CimInstance Win32_ComputerSystemProduct
$bios = Get-CimInstance Win32_BIOS
$cpu  = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name.Trim()
$cv   = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'

Out-Line "# Touchpad sleep/lock diagnostic (Windows Touchpad Sleep Fix $script:TouchpadFixVersion)" Cyan
Out-Line ''
Out-Line '## System' Cyan
Out-Check 'Manufacturer / model'  "$($cs.Manufacturer) $($csp.Version) ($($cs.Model))" info
Out-Check 'BIOS'                  "$($bios.SMBIOSBIOSVersion) ($(([datetime]$bios.ReleaseDate).ToString('yyyy-MM-dd')))" info
Out-Check 'CPU'                   $cpu info
$build = [int]$cv.CurrentBuild
$product = if ($build -ge 22000) { $cv.ProductName -replace 'Windows 10', 'Windows 11' } else { $cv.ProductName }   # registry still says "Windows 10" on 11
Out-Check 'Windows'               "$product $($cv.DisplayVersion) build $build.$($cv.UBR)" info
if ($build -lt 19041) { Out-Check 'Windows version' 'too old for this fix (needs build 19041+)' bad }

$sleep = (powercfg /a) -join "`n"
$available = ($sleep -split 'not available')[0]   # English output; on other languages this is informational only
$s0 = $available -match 'S0 Low Power Idle'
$s3 = $available -match 'Standby \(S3\)'
Out-Check 'Sleep type' $(if ($s0) { 'Modern Standby (S0ix)' } elseif ($s3) { 'Classic S3 sleep' } else { 'unknown' }) info
$fast = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power').HiberbootEnabled
Out-Check 'Fast Startup' $(if ($fast -eq 1) { 'ON' } else { 'OFF' }) info

Out-Line ''
Out-Line '## Touchpad chain' Cyan
$score = 0; $applies = $false
$tp = Get-Touchpad
if (-not $tp) {
    Out-Check 'I2C HID touchpad' 'NOT FOUND (touchpad is probably PS/2, SMBus or USB)' bad
} else {
    $applies = $true
    $isTp = Test-IsTouchpad $tp
    Out-Check 'I2C HID device' "$($tp.InstanceId)$(if (-not $isTp) { ' (could not confirm it is the touchpad)' })" $(if ($isTp) { 'ok' } else { 'warn' })
    $drv = Get-DevProp $tp.InstanceId 'DEVPKEY_Device_DriverInfPath'
    Out-Check 'Touchpad driver' "$drv $(Get-DevProp $tp.InstanceId 'DEVPKEY_Device_DriverVersion')" info
    if (-not $tp.Present) { Out-Check 'Touchpad state' 'MISSING right now (dropped off the bus)' bad; $score += 3 }
    elseif ($tp.Status -ne 'OK') { Out-Check 'Touchpad state' "$($tp.Status), code $(Get-DevProp $tp.InstanceId 'DEVPKEY_Device_ProblemCode')" bad; $score += 3 }
    else { Out-Check 'Touchpad state' 'present, OK' ok }

    $wmi = Get-AllowTurnOff $tp.InstanceId
    if ($wmi -and $wmi.Enable) { Out-Check 'Touchpad power saving' "ON ('Allow the computer to turn off this device')" warn; $score += 1 }
    elseif ($wmi)              { Out-Check 'Touchpad power saving' 'OFF' ok }
    else                       { Out-Check 'Touchpad power saving' 'not exposed' info }

    $parent = Get-DevProp $tp.InstanceId 'DEVPKEY_Device_Parent'
    if ($parent) {
        $p = Get-PnpDevice -InstanceId $parent
        Out-Check 'Parent I2C controller' "$($p.FriendlyName) [$parent] $($p.Status)" $(if ($p.Status -eq 'OK') { 'ok' } else { 'bad' })
    }
}
$gpios = @(Get-GpioControllers)
if (-not $gpios) { Out-Check 'GPIO controller' 'none found' warn }
foreach ($g in $gpios) {
    $code = Get-DevProp $g.InstanceId 'DEVPKEY_Device_ProblemCode'
    $ver  = Get-DevProp $g.InstanceId 'DEVPKEY_Device_DriverVersion'
    if ($g.Status -ne 'OK') { Out-Check 'GPIO controller' "$($g.FriendlyName) [$($g.InstanceId)] ERROR code $code (driver $ver)" bad; $score += 3 }
    else { Out-Check 'GPIO controller' "$($g.FriendlyName) [$($g.InstanceId)] OK (driver $ver)" ok }
}

Out-Line ''
Out-Line "## Event history (last $Days days)" Cyan
$since = (Get-Date).AddDays(-$Days)
$sys = Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41, 42, 107; StartTime = $since }
$resumes = @($sys | Where-Object Id -eq 107).Count
$crashes = @($sys | Where-Object Id -eq 41)
$dpc     = @($crashes | Where-Object { $_.Properties[0].Value -eq 0x133 }).Count
Out-Check 'Resumes from sleep'          "$resumes" info
Out-Check 'Unclean restarts (KP 41)'    "$($crashes.Count)" $(if ($crashes.Count) { 'warn' } else { 'ok' })
Out-Check 'DPC_WATCHDOG (0x133) crashes' "$dpc" $(if ($dpc) { 'bad' } else { 'ok' })
if ($dpc) { $score += 2 }
if ($tp) {
    $acpiId = ($tp.InstanceId -split '\\')[1]
    $pnp = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Kernel-PnP/Configuration'; StartTime = $since } |
           Where-Object { $_.Message -match [regex]::Escape($acpiId) }
    Out-Check 'Touchpad (re)installs' "$(@($pnp | Where-Object Id -eq 400).Count)" info
}
$tf = Join-Path $env:ProgramData 'TouchpadFix\backup\settings.json'
Out-Check 'Touchpad Sleep Fix installed' $(if (Test-Path $tf) { 'yes' } else { 'no' }) info

Out-Line ''
Out-Line '## Verdict' Cyan
if (-not $applies) {
    Out-Line 'This fix does NOT apply: no I2C HID touchpad was found. See docs/TROUBLESHOOTING.md for other touchpad types.' Yellow
} elseif ($score -ge 3) {
    Out-Line 'STRONG MATCH: the touchpad chain is failing right now or has caused crashes. Install the fix (Install.cmd).' Red
} elseif ($score -ge 1) {
    Out-Line 'LIKELY MATCH: I2C touchpad with risk factors present. If your touchpad dies after sleep/lock, install the fix.' Yellow
} else {
    Out-Line 'I2C touchpad found and healthy right now. Run this again right after the touchpad stops working for a clearer verdict.' Green
}

if ($OutFile) {
    $md = @('```text') + $lines + @('```')
    $md | Set-Content -Path $OutFile -Encoding UTF8
    Write-Host "`nReport saved to $OutFile (contains no serial number, user name or computer name)." -ForegroundColor Cyan
}
