# Troubleshooting

## Diagnose by hand (what `Diagnose.cmd` automates)

Run these in PowerShell **right after** the touchpad stops working. They're all read-only.

```powershell
# 1. Is the touchpad an I2C HID device, and is it present?
Get-PnpDevice -Class HIDClass | Where-Object InstanceId -like 'ACPI\*' | Format-Table Status, Present, FriendlyName, InstanceId

# 2. Are the GPIO / I2C controllers healthy? (look for Error / Code 43)
Get-PnpDevice -PresentOnly | Where-Object { $_.FriendlyName -match 'GPIO|I2C' } | Format-Table Status, FriendlyName, InstanceId

# 3. Sleep type: S3 (classic) or S0 Low Power Idle (Modern Standby)
powercfg /a

# 4. Recent sleep/resume and unclean restarts (bugcheck 307 = 0x133 DPC_WATCHDOG_VIOLATION)
Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-Power'; Id=41,42,107} -MaxEvents 30 |
  Format-Table TimeCreated, Id, @{n='Info'; e={ ($_.Message -split "`n")[0] }} -Wrap
```

How to read the results:

| Finding | Meaning |
|---|---|
| GPIO controller `Error`, problem code 43 | Failure mode A. The fix's automatic recovery handles it |
| Touchpad `Present = False` | Mode A, the touchpad dropped off the bus |
| Everything `OK` but the touchpad is dead | Mode B. The power fix prevents it; Ctrl+Alt+T recovers it |
| No `ACPI\...` HID device at all | Not an I2C touchpad, so this fix doesn't apply |

## Common questions

**The touchpad is still dead after Ctrl+Alt+T.**
Look at the last lines of `Status.cmd`. If they say "NOT recoverable in software", the hardware or firmware is latched in a bad state. Run `shutdown /s /full /t 0`, unplug the charger, hold the power button for 15-20 seconds, then start the laptop. If this happens often, install with `-DisableFastStartup`.

**Installer says "No I2C HID touchpad was found".**
Your touchpad uses PS/2, SMBus or USB. Check whether it shows under *Mice and other pointing devices* as "Synaptics SMBus TouchPad", "ELAN PS/2 Port" or similar. Those need the vendor's driver from your laptop manufacturer's support site.

**Installer says the touchpad "is not present right now".**
Restart, or do the full power-off above, so the touchpad works, then install. The installer has to see the device to apply the power setting.

**Did it break something?**
Run `Uninstall.cmd`. Every change is reverted from the backup. You can also import the `.reg` files in `C:\ProgramData\TouchpadFix\backup`, or use the restore point "Before Touchpad Sleep Fix".

**The tasks don't show in Task Scheduler.**
Open Task Scheduler **as administrator**. Tasks that run as SYSTEM are hidden from non-admin views. From an admin PowerShell: `Get-ScheduledTask -TaskPath '\TouchpadFix\'`.

**Can I see whether the fix is doing anything?**
Yes. Every wake from sleep writes `before:` and `after:` lines to `C:\ProgramData\TouchpadFix\recover.log`. A `before:` line with `present=False` or a GPIO `code=43` is a failure that was caught and repaired.

## When it's probably hardware

Suspect the touchpad, its ribbon cable or the board if any of these hold:

- The log shows failures many times a day even with the power fix applied.
- Failures happen when you **press on or flex** the palm rest.
- The touchpad disappears even during normal use, with no sleep involved, and only a full power-off brings it back.

Run your manufacturer's hardware diagnostics, such as Lenovo Diagnostics, HP PC Hardware Diagnostics or Dell SupportAssist. Open a warranty case and attach `touchpad-report.md` and `recover.log` as evidence.

## Also worth checking (not changed by this tool)

- **BIOS/UEFI**: make sure you have the latest release *for your exact model* from the manufacturer's support site. Read the changelog and update only if it mentions touchpad, I2C, GPIO, sleep or resume fixes.
- **Chipset drivers**: install only from your laptop manufacturer or AMD/Intel directly, never from third-party "driver updater" tools. Those often install mismatched packages; Intel Serial IO drivers on an AMD laptop are a common sign.
