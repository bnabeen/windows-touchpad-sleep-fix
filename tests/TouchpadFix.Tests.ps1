<#
  Unit tests - no admin needed, nothing on the system is changed.
  Device queries are mocked, so the tests describe laptops other than the one running them.

  Run:   .\tests\Run-Tests.ps1
  Works with Pester 3.4 (ships with Windows 10/11) and later 3.x/4.x.
#>
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$src  = Join-Path (Split-Path -Parent $here) 'src'
. (Join-Path $src 'TouchpadFix.Common.ps1')

function New-Dev($Id, $Name = 'dev', $Status = 'OK', $Present = $true) {
    [pscustomobject]@{ InstanceId = $Id; FriendlyName = $Name; Status = $Status; Present = $Present }
}

$okGpio   = New-Dev 'ACPI\AMDI0030\0' 'AMD GPIO Controller'
$badGpio  = New-Dev 'ACPI\AMDI0030\0' 'AMD GPIO Controller' 'Error'
$i2c0     = New-Dev 'ACPI\AMDI0010\0' 'AMD I2C Controller'
$i2c1     = New-Dev 'ACPI\AMDI0010\1' 'AMD I2C Controller'
$tpOk     = New-Dev 'ACPI\SYNA2BA6\5' 'I2C HID Device'
$tpGone   = New-Dev 'ACPI\SYNA2BA6\5' 'I2C HID Device' 'Unknown' $false
$tpError  = New-Dev 'ACPI\SYNA2BA6\5' 'I2C HID Device' 'Error'

Describe 'Get-NextRepairStep (repair decisions)' {

    It 'healthy chain, Check mode -> nothing to do' {
        (Get-NextRepairStep -Gpios @($okGpio) -Touchpad $tpOk -Mode Check).Action | Should Be 'Done'
    }
    It 'healthy chain, Resume mode -> re-initialise touchpad once' {
        $s = Get-NextRepairStep -Gpios @($okGpio) -Touchpad $tpOk -Mode Resume
        $s.Action  | Should Be 'RestartTouchpad'
        $s.Targets | Should Be 'ACPI\SYNA2BA6\5'
        (Get-NextRepairStep -Gpios @($okGpio) -Touchpad $tpOk -Mode Resume -Done 'RestartTouchpad').Action | Should Be 'Done'
    }
    It 'healthy chain, Force mode -> re-initialise touchpad' {
        (Get-NextRepairStep -Gpios @($okGpio) -Touchpad $tpOk -Mode Force).Action | Should Be 'RestartTouchpad'
    }
    It 'mode A: GPIO Code 43 -> GPIO is restarted first' {
        $s = Get-NextRepairStep -Gpios @($badGpio) -Touchpad $tpGone -TouchpadParent 'ACPI\AMDI0010\0' -Mode Check
        $s.Action  | Should Be 'RestartGpio'
        $s.Targets | Should Be 'ACPI\AMDI0030\0'
    }
    It 'mode A: after GPIO restart the touchpad is still missing -> its parent I2C controller is restarted' {
        $s = Get-NextRepairStep -Gpios @($okGpio) -Touchpad $tpGone -TouchpadParent 'ACPI\AMDI0010\0' -I2cControllers @($i2c0, $i2c1) -Mode Check -Done 'RestartGpio'
        $s.Action  | Should Be 'RestartI2c'
        @($s.Targets).Count | Should Be 1
        $s.Targets | Should Be 'ACPI\AMDI0010\0'
    }
    It 'touchpad missing with unknown parent -> all I2C controllers are restarted' {
        $s = Get-NextRepairStep -Gpios @($okGpio) -Touchpad $null -I2cControllers @($i2c0, $i2c1) -Mode Check
        $s.Action | Should Be 'RestartI2c'
        @($s.Targets).Count | Should Be 2
    }
    It 'touchpad missing and no I2C controller known -> gives up cleanly' {
        (Get-NextRepairStep -Gpios @() -Touchpad $null -I2cControllers @() -Mode Check).Action | Should Be 'Done'
    }
    It 'touchpad still missing after every repair -> gives up (full power-off needed)' {
        $s = Get-NextRepairStep -Gpios @($badGpio) -Touchpad $tpGone -TouchpadParent 'ACPI\AMDI0010\0' -Mode Resume -Done 'RestartGpio','RestartI2c'
        $s.Action | Should Be 'Done'
    }
    It 'touchpad re-appears after I2C restart on a Resume run -> it is also re-initialised' {
        (Get-NextRepairStep -Gpios @($okGpio) -Touchpad $tpOk -Mode Resume -Done 'RestartI2c').Action | Should Be 'RestartTouchpad'
    }
    It 'touchpad present but in error, Check mode -> touchpad restarted' {
        $s = Get-NextRepairStep -Gpios @($okGpio) -Touchpad $tpError -Mode Check
        $s.Action | Should Be 'RestartTouchpad'
        $s.Reason | Should Match 'status Error'
    }
    It 'no GPIO controller at all (some Intel designs) -> still handles the touchpad' {
        (Get-NextRepairStep -Gpios @() -Touchpad $tpError -Mode Check).Action | Should Be 'RestartTouchpad'
    }
    It 'multiple GPIO controllers -> only the failed ones are restarted' {
        $g2 = New-Dev 'ACPI\INT34C5\0' 'Intel Serial IO GPIO' 'Error'
        $s = Get-NextRepairStep -Gpios @($okGpio, $g2) -Touchpad $tpOk -Mode Check
        @($s.Targets).Count | Should Be 1
        $s.Targets | Should Be 'ACPI\INT34C5\0'
    }
    It 'never repeats an action and always terminates within 3 steps, even if nothing improves' {
        $done = @(); $n = 0
        while ($n -lt 10) {
            $s = Get-NextRepairStep -Gpios @($badGpio) -Touchpad $tpError -I2cControllers @($i2c0) -Mode Force -Done $done
            if ($s.Action -eq 'Done') { break }
            ($done -contains $s.Action) | Should Be $false
            $done += $s.Action; $n++
        }
        $n | Should BeLessThan 4
    }
}

Describe 'Helpers' {
    It 'ConvertTo-AcpiId extracts the ACPI ID from a HID collection instance' {
        ConvertTo-AcpiId 'HID\SYNA2BA6&COL02\4&34F88329&1&0001' | Should Be 'SYNA2BA6'
        ConvertTo-AcpiId 'HID\elan0626&Col01\5&1&0000'          | Should Be 'ELAN0626'
        ConvertTo-AcpiId 'garbage'                              | Should BeNullOrEmpty
    }
    It 'pnputil exit codes: 0 and 3010 are success, others are failures' {
        Test-RestartExitCode 0    | Should Be $true
        Test-RestartExitCode 3010 | Should Be $true
        Test-RestartExitCode 1    | Should Be $false
        Test-RestartExitCode 5    | Should Be $false
    }
}

Describe 'Device detection (mocked laptops)' {

    Context 'Synaptics touchpad + I2C touchscreen, English Windows' {
        Mock Get-PnpDevice {
            @(
                (New-Dev 'ACPI\SYNA2BA6\5' 'I2C HID Device'),
                (New-Dev 'ACPI\WCOM50C1\0' 'I2C HID Device'),
                (New-Dev 'HID\SYNA2BA6&COL02\4&1&0001' 'HID-compliant touch pad'),
                (New-Dev 'HID\WCOM50C1&COL01\4&2&0000' 'HID-compliant touch screen'),
                (New-Dev 'HID\VID_046D&PID_C52B\7&1&0000' 'HID-compliant mouse')
            )
        } -ParameterFilter { $Class -eq 'HIDClass' }
        Mock Get-PnpDeviceProperty {
            $d = switch ($KeyName) {
                'DEVPKEY_Device_CompatibleIds' { if ($InstanceId -like 'ACPI\*') { @('ACPI\PNP0C50', 'PNP0C50') } }
                'DEVPKEY_Device_LastArrivalDate' { Get-Date }
            }
            [pscustomobject]@{ InstanceId = $InstanceId; KeyName = $KeyName; Data = $d }
        }

        It 'finds the touchpad, not the touchscreen' {
            $script:TouchpadIdCache = $null
            (Get-Touchpad).InstanceId | Should Be 'ACPI\SYNA2BA6\5'
        }
        It 'lists both as I2C HID devices' {
            @(Get-I2cHidDevices).Count | Should Be 2
        }
        It 'uses the fast name match (no hardware-ID lookup needed)' {
            $script:TouchpadIdCache = $null
            Get-TouchpadAcpiIds | Out-Null
            Assert-MockCalled Get-PnpDeviceProperty -Times 0 -Scope It -ParameterFilter { $KeyName -eq 'DEVPKEY_Device_HardwareIds' }
        }
    }

    Context 'ELAN touchpad on non-English Windows (French device names)' {
        Mock Get-PnpDevice {
            @(
                (New-Dev 'ACPI\ELAN0626\4&1&0' 'Peripherique HID I2C'),
                (New-Dev 'HID\ELAN0626&COL02\5&1&0001' 'Pave tactile HID')
            )
        } -ParameterFilter { $Class -eq 'HIDClass' }
        Mock Get-PnpDeviceProperty {
            foreach ($id in $InstanceId) {
                $d = switch ($KeyName) {
                    'DEVPKEY_Device_CompatibleIds' { if ($id -like 'ACPI\*') { @('ACPI\PNP0C50') } }
                    'DEVPKEY_Device_HardwareIds'   { if ($id -like 'HID\ELAN0626&COL02*') { @('HID\ELAN0626&Col02', 'HID_DEVICE_UP:000D_U:0005', 'HID_DEVICE') } else { @('HID_DEVICE') } }
                    default { $null }
                }
                [pscustomobject]@{ InstanceId = $id; KeyName = $KeyName; Data = $d }
            }
        }

        It 'identifies the touchpad by its HID usage (language-independent)' {
            $script:TouchpadIdCache = $null
            $ids = @(Get-TouchpadAcpiIds)
            ($ids -contains 'ELAN0626') | Should Be $true
            (Get-Touchpad).InstanceId | Should Be 'ACPI\ELAN0626\4&1&0'
        }
    }

    Context 'Touchpad that dropped off the bus (not present) plus an older phantom instance' {
        Mock Get-PnpDevice {
            @(
                (New-Dev 'ACPI\SYNA2BA6\4' 'I2C HID Device' 'Unknown' $false),
                (New-Dev 'ACPI\SYNA2BA6\5' 'I2C HID Device' 'Unknown' $false),
                (New-Dev 'HID\SYNA2BA6&COL02\4&1&0001' 'HID-compliant touch pad' 'Unknown' $false)
            )
        } -ParameterFilter { $Class -eq 'HIDClass' }
        Mock Get-PnpDeviceProperty {
            $d = switch ($KeyName) {
                'DEVPKEY_Device_CompatibleIds'   { if ($InstanceId -like 'ACPI\*') { @('ACPI\PNP0C50') } }
                'DEVPKEY_Device_LastArrivalDate' { if ($InstanceId -eq 'ACPI\SYNA2BA6\5') { (Get-Date) } else { (Get-Date).AddDays(-60) } }
            }
            [pscustomobject]@{ InstanceId = $InstanceId; KeyName = $KeyName; Data = $d }
        }

        It 'still returns the touchpad (most recently used instance) so it can be repaired' {
            $script:TouchpadIdCache = $null
            $tp = Get-Touchpad
            $tp.InstanceId | Should Be 'ACPI\SYNA2BA6\5'
            $tp.Present    | Should Be $false
        }
    }

    Context 'Laptop with a PS/2 touchpad (no I2C HID device)' {
        Mock Get-PnpDevice { @((New-Dev 'HID\VID_046D&PID_C52B\7&1&0000' 'HID-compliant mouse')) } -ParameterFilter { $Class -eq 'HIDClass' }
        Mock Get-PnpDeviceProperty { [pscustomobject]@{ InstanceId = $InstanceId; KeyName = $KeyName; Data = $null } }

        It 'reports no touchpad (installer will refuse, diagnose says "does not apply")' {
            $script:TouchpadIdCache = $null
            Get-Touchpad | Should BeNullOrEmpty
        }
    }

    Context 'GPIO and I2C controller detection (AMD + Intel names)' {
        Mock Get-PnpDevice {
            @(
                (New-Dev 'ACPI\AMDI0030\0' 'AMD GPIO Controller'),
                (New-Dev 'ACPI\INT34C5\0' 'Intel(R) Serial IO GPIO Host Controller - INT34C5'),
                (New-Dev 'ACPI\AMDI0010\0' 'AMD I2C Controller'),
                (New-Dev 'PCI\VEN_8086&DEV_A0E8\3&1&0' 'Intel(R) Serial IO I2C Host Controller - A0E8'),
                (New-Dev 'ACPI\PNP0C0D\0' 'ACPI Lid')
            )
        } -ParameterFilter { $Class -eq 'System' }

        It 'finds both GPIO controllers and nothing else' {
            $g = @(Get-GpioControllers)
            $g.Count | Should Be 2
            ($g.InstanceId -contains 'ACPI\PNP0C0D\0') | Should Be $false
        }
        It 'finds AMD (ACPI) and Intel Serial IO (PCI) I2C controllers' {
            $ids = @(Get-I2cControllers | ForEach-Object InstanceId)
            ($ids -contains 'ACPI\AMDI0010\0') | Should Be $true
            ($ids -contains 'PCI\VEN_8086&DEV_A0E8\3&1&0') | Should Be $true
            $ids.Count | Should Be 2
        }
    }
}
