# How it works

## The hardware chain

An I2C HID touchpad needs three things to work. If any one of them fails, the touchpad goes dead while a USB mouse keeps working:

```text
 GPIO controller  --interrupt line-->  I2C HID touchpad  <--data (I2C bus)-->  I2C controller
 (AMDI0030 / Intel Serial IO GPIO)     (ACPI\SYNA..., ELAN..., PNP0C50)        (AMDI0010 / Intel Serial IO I2C)
```

- The **I2C controller** carries the data.
- The **GPIO controller** carries the touchpad's *interrupt* line, the signal that says "I have new finger data". The ACPI firmware declares the touchpad as **depending on** the GPIO controller. Windows won't even enumerate the touchpad unless the GPIO controller has started.
- Windows' inbox driver `hidi2c.sys` talks to the touchpad over the bus, using the HID-over-I2C protocol (reset, set power, read reports).

## The failure modes

| Mode | What you see | Device Manager | Underlying cause |
|---|---|---|---|
| **A. Disappears** | Dead after sleep, crash or boot | GPIO controller **Code 43**. "I2C HID Device" gone | The GPIO controller fails to restore after resume or at boot. The touchpad loses its interrupt dependency and is not enumerated |
| **B. Present but dead** | Dies after sleep/lock or **during use** | Everything shows **OK** | The touchpad was put into low power (D3) and did not come back properly, or its interrupt was lost. No error is reported because the driver believes the device is fine |
| **B'. Interrupt storm** | Freezes, sluggishness, `DPC_WATCHDOG_VIOLATION` (0x133) | Varies | The mirror image of B: a mis-restored interrupt line fires continuously and starves the CPU |

"Lock" on its own doesn't power anything down. Failures that seem to follow a lock are almost always **lock, then idle sleep**. Check `Kernel-Power` event 42 with `Sleep Reason: System Idle` in Event Viewer.

## Why the usual fixes don't stick

- **Reinstalling or updating the touchpad driver:** most I2C touchpads use the **inbox** `hidi2c` driver. "Updating" it reinstalls the same thing.
- **Updating chipset drivers:** OEM chipset packages often ship the *same* GPIO driver build. On the reference ThinkBook, the vendor package's `amdgpio2.sys` turned out to be byte-for-byte the same code as the installed one, only signed differently.
- **Restarting:** it works because it re-initialises the whole chain, but only until the next failed transition.

## What the fix changes

### 1. Touchpad power saving off (prevents mode B)

The fix sets "Allow the computer to turn off this device to save power" to off for the touchpad only, through the documented WMI class `root\wmi:MSPower_DeviceEnable`. This is the same switch as Device Manager -> I2C HID Device -> Power Management. The touchpad no longer drops into D3 when idle, so it can no longer fail to come back from it. The extra power draw is negligible, since the touchpad is powered whenever you use it anyway.

### 2. Automatic recovery (catches A and B when they still happen)

`Recover-Touchpad.ps1` runs as SYSTEM from two scheduled tasks:

| Task | Trigger | Mode |
|---|---|---|
| `\TouchpadFix\TouchpadFix-Resume` | Event `Kernel-Power 107` ("The system has resumed from sleep") | `Resume`: always re-initialise the touchpad, plus repairs |
| `\TouchpadFix\TouchpadFix-Check` | Boot (+30 s) and every session **unlock** | `Check`: repair only if broken |

Repair logic (all through `pnputil`, which ships with Windows):

1. For each GPIO controller that isn't `OK`: `pnputil /restart-device <GPIO>`.
2. If the touchpad isn't present: restart its **parent I2C controller**, then `pnputil /scan-devices`, so ACPI re-enumerates it now that GPIO is up.
3. If the touchpad is present but in error, or on resume: `pnputil /restart-device <touchpad>`. This disconnects and reconnects the interrupt, which reprograms the GPIO pin, and sends the touchpad a fresh HID reset and power-on.

Restarting the touchpad takes about 1-2 seconds and is harmless if it was already working.

### 3. Manual hotkey

The Start Menu shortcut "Fix Touchpad" (Ctrl+Alt+T) runs the same script in `Force` mode with elevation. It covers the rare drop **during** use, which no event can detect.

### Fast Startup

With Fast Startup on, "Shut down" hibernates the kernel and its driver state, so a broken GPIO/touchpad state can survive a "shutdown". `-DisableFastStartup` sets `HiberbootEnabled = 0`. That's the same as Control Panel -> Power Options -> "Turn on fast startup" unticked. Hibernate stays available. It's opt-in because the cost is a slightly slower cold boot. "Restart" always bypasses Fast Startup.

## Files and locations

| Path | Contents |
|---|---|
| `C:\Program Files\TouchpadFix\` | Installed scripts (admin-write only) |
| `C:\ProgramData\TouchpadFix\recover.log` | Every run, state before and after, rotated at 1 MB |
| `C:\ProgramData\TouchpadFix\backup\` | `settings.json` (original values) and `.reg` exports |
| Task Scheduler `\TouchpadFix\` | The two tasks |
| `C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Fix Touchpad.lnk` | Hotkey shortcut |
