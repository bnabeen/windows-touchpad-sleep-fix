# Case study: Lenovo ThinkBook 15 G3 ACL (21A4)

The investigation this project came out of. Identifying details have been removed.

## System

| Item | Value |
|---|---|
| Model | Lenovo ThinkBook 15 G3 ACL, machine type 21A4 |
| CPU | AMD Ryzen 7 5700U |
| BIOS / EC | GQCN45WW (v1.31, 2024-10) / EC 1.45, the current release at the time |
| OS | Windows 11 Pro 26H2, build 26300 |
| Sleep | Classic S3 only (no Modern Standby) |
| Touchpad | Synaptics `SYNA2BA6`, I2C HID, inbox `hidi2c.inf` |
| Chain | `ACPI\AMDI0030` GPIO (`amdgpio2` 2.2.0.130) -> touchpad <- `ACPI\AMDI0010` I2C (`amdi2c` 1.2.0.124) |

## Symptoms

The touchpad stopped responding after sleep or lock, sometimes during use, while a USB mouse kept working. The problem had gone on for a long time, and repeated generic troubleshooting hadn't fixed it.

## Evidence

1. **Device Manager:** the AMD GPIO Controller was in **Code 43**. "I2C HID Device" and all four HID collections (touch pad, mouse, input configuration, vendor) were **not present**. Both I2C controllers were OK.
2. **Event log:** 3-6 S3 cycles per day, mostly `Sleep Reason: System Idle`. That fits "fails after lock", which in practice was lock followed by idle sleep.
3. **Crash:** `Kernel-Power 41` with bugcheck **0x133 DPC_WATCHDOG_VIOLATION** (cumulative DPC timeout). After that crash the GPIO controller came straight back up in Code 43.
4. **A second hang** started with services timing out for 45 s each **before** any sleep, which points to CPU starvation.
5. **Power setting:** "Allow the computer to turn off this device" was **ON** for the touchpad.
6. **Driver store:** Intel Serial IO and QuickI2C packages were installed on this AMD laptop. They were left over from earlier driver-tool use; harmless, but noise.

## Controlled tests

| # | Action | Result |
|---|---|---|
| T1 | `pnputil /restart-device ACPI\AMDI0030\0` | GPIO Code 43 -> OK. Touchpad **still missing** |
| T2 | Restart I2C controller + `pnputil /scan-devices` | Touchpad **still missing** (firmware state latched after the crash) |
| T3 | Full shutdown (`shutdown /s /t 0`), charger unplugged, power button held 20 s | Touchpad **works** |
| T5 | Touchpad stopped **during use**, with no sleep | All devices **OK and present**, but no input (mode B) |
| T6 | `pnputil /restart-device ACPI\SYNA2BA6\5` | Touchpad **restored** |
| T7/T8 | Extracted Lenovo's AMD Chipset Driver package and compared drivers with signatures stripped | `amdgpio2.sys` is **identical code** to the installed one; Lenovo's I2C driver is *older*. A driver change would not help |

## Conclusion

- Two failure modes (A: GPIO Code 43 so the touchpad disappears; B: present but silent) and one storm variant (0x133).
- Not a driver version problem. The OEM package has the same GPIO code, and the BIOS was already current.
- Fix: disable touchpad runtime power-down, plus automatic re-initialisation on resume, unlock and boot, plus a manual hotkey. That's what this project installs.

## Unrelated issues seen on the same machine (not addressed)

AMD graphics driver TDRs (`amdkmdag.sys`, LiveKernelEvent 141), MediaTek MT7921 Wi-Fi resets and ELAN fingerprint driver crashes.
