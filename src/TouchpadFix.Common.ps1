# TouchpadFix.Common.ps1 - shared device detection used by all scripts.
# Dot-source it:  . (Join-Path $PSScriptRoot 'TouchpadFix.Common.ps1')
# Read-only: nothing in this file changes the system.

$script:TouchpadFixVersion = '1.0.0'

function Test-IsAdmin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-DevProp([string]$Id, [string]$Key) {
    (Get-PnpDeviceProperty -InstanceId $Id -KeyName $Key -ErrorAction SilentlyContinue).Data
}

function Get-I2cHidDevices {
    # Every ACPI "HID over I2C" device (compatible ID PNP0C50), present or not.
    Get-PnpDevice -Class HIDClass -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceId -like 'ACPI\*' } |
        Where-Object {
            $c = Get-DevProp $_.InstanceId 'DEVPKEY_Device_CompatibleIds'
            ($c -contains 'ACPI\PNP0C50') -or ($c -contains 'PNP0C50')
        }
}

$script:TouchpadIdCache = $null

function ConvertTo-AcpiId([string]$HidInstanceId) {
    # HID\SYNA2BA6&COL02\4&34F88329&1&0001  ->  SYNA2BA6
    $parts = $HidInstanceId -split '\\'
    if ($parts.Count -lt 2) { return $null }
    ($parts[1] -split '&')[0].ToUpper()
}

function Get-TouchpadAcpiIds {
    # ACPI\SYNA2BA6\5 exposes HID\SYNA2BA6&COLxx children; one of them is the touch pad collection.
    # Returns the ACPI IDs (e.g. SYNA2BA6) that own a touch pad collection, present or not. Cached per run.
    # 1st: English friendly name "HID-compliant touch pad" (fast).
    # 2nd: language-independent HID usage "Digitizer / Touch Pad" (UP:000D U:0005) in HardwareIds (slower).
    if ($null -ne $script:TouchpadIdCache) { return $script:TouchpadIdCache }
    $cols = @(Get-PnpDevice -Class HIDClass -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -like 'HID\*&COL*' })
    $hits = @($cols | Where-Object { $_.FriendlyName -match 'touch ?pad' } | ForEach-Object InstanceId)
    if (-not $hits -and $cols) {
        $hits = @(Get-PnpDeviceProperty -InstanceId @($cols | ForEach-Object InstanceId) -KeyName DEVPKEY_Device_HardwareIds -ErrorAction SilentlyContinue |
                  Where-Object { $_.Data -contains 'HID_DEVICE_UP:000D_U:0005' } | ForEach-Object InstanceId)
    }
    $script:TouchpadIdCache = @($hits | ForEach-Object { ConvertTo-AcpiId $_ } | Where-Object { $_ } | Sort-Object -Unique)
    return $script:TouchpadIdCache
}

function Test-IsTouchpad($Device, $TouchpadIds = (Get-TouchpadAcpiIds)) {
    $TouchpadIds -contains (($Device.InstanceId -split '\\')[1]).ToUpper()
}

function Get-Touchpad {
    # Best I2C HID touchpad: touchpad-looking devices first, then present, then most recently arrived.
    # Falls back to any I2C HID device if nothing identifies itself as a touch pad.
    $ids = @(Get-TouchpadAcpiIds)
    Get-I2cHidDevices |
        Sort-Object @{ Expression = { [int](Test-IsTouchpad $_ $ids) }; Descending = $true },
                    @{ Expression = { [int][bool]$_.Present };   Descending = $true },
                    @{ Expression = { Get-DevProp $_.InstanceId 'DEVPKEY_Device_LastArrivalDate' }; Descending = $true } |
        Select-Object -First 1
}

function Get-GpioControllers {
    # AMD (AMDI0030...) and Intel Serial IO GPIO (INT34xx / INTC10xx) host controllers.
    Get-PnpDevice -Class System -PresentOnly -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceId -like 'ACPI\*' -and $_.FriendlyName -match 'GPIO' }
}

function Get-I2cControllers {
    # AMD I2C controllers are ACPI devices (AMDI0010); Intel Serial IO I2C controllers are PCI devices.
    Get-PnpDevice -Class System -PresentOnly -ErrorAction SilentlyContinue |
        Where-Object { ($_.InstanceId -like 'ACPI\*' -or $_.InstanceId -like 'PCI\*') -and $_.FriendlyName -match 'I2C' -and $_.FriendlyName -notmatch 'HID' }
}

function Get-AllowTurnOff([string]$InstanceId) {
    # "Allow the computer to turn off this device to save power" (Device Manager > Power Management).
    Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction SilentlyContinue |
        Where-Object { $_.InstanceName -like "${InstanceId}_*" } | Select-Object -First 1
}

function Get-NextRepairStep {
    <#
      Pure decision function (no system calls) - unit tested in tests\TouchpadFix.Tests.ps1.
      Given the current device state, the run mode and the steps already taken, returns the next step:
        @{ Action = 'RestartGpio' | 'RestartI2c' | 'RestartTouchpad' | 'Done'; Targets = @(ids); Reason = '...' }
      Each action is taken at most once per run, so the loop in Recover-Touchpad.ps1 always terminates.
    #>
    param(
        [object[]]$Gpios = @(),
        [object]$Touchpad,
        [object[]]$I2cControllers = @(),
        [string]$TouchpadParent,
        [ValidateSet('Check','Resume','Force')][string]$Mode = 'Check',
        [string[]]$Done = @()
    )
    $badGpio = @($Gpios | Where-Object { $_ -and $_.Status -ne 'OK' })
    if ($badGpio -and $Done -notcontains 'RestartGpio') {
        return @{ Action = 'RestartGpio'; Targets = @($badGpio | ForEach-Object InstanceId)
                  Reason = 'GPIO controller not OK (touchpad has no interrupt line)' }
    }
    $missing = (-not $Touchpad) -or (-not $Touchpad.Present)
    if ($missing) {
        if ($Done -notcontains 'RestartI2c') {
            $targets = if ($TouchpadParent) { @($TouchpadParent) } else { @($I2cControllers | ForEach-Object InstanceId) }
            if ($targets) { return @{ Action = 'RestartI2c'; Targets = $targets; Reason = 'touchpad not present; re-enumerate it' } }
        }
        return @{ Action = 'Done'; Targets = @(); Reason = 'touchpad missing; nothing more to try in software' }
    }
    if ($Done -notcontains 'RestartTouchpad') {
        if ($Touchpad.Status -ne 'OK') {
            return @{ Action = 'RestartTouchpad'; Targets = @($Touchpad.InstanceId); Reason = "touchpad status $($Touchpad.Status)" }
        }
        if ($Mode -in @('Resume','Force')) {
            return @{ Action = 'RestartTouchpad'; Targets = @($Touchpad.InstanceId); Reason = "$Mode run" }
        }
    }
    return @{ Action = 'Done'; Targets = @(); Reason = 'nothing (more) to repair' }
}

function Test-RestartExitCode([int]$Code) {
    # pnputil: 0 = success, 3010 = success but a reboot is required to finish.
    $Code -eq 0 -or $Code -eq 3010
}

function Format-Device($Device) {
    if (-not $Device) { return 'not found' }
    $code = Get-DevProp $Device.InstanceId 'DEVPKEY_Device_ProblemCode'
    '{0} [{1}] present={2} status={3} code={4}' -f $Device.FriendlyName, $Device.InstanceId, $Device.Present, $Device.Status, $code
}
