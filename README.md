# Windows Touchpad Sleep Fix

**Fixes laptop touchpads that stop working after sleep, lock, or randomly while in use, on Windows 10 and 11, while a USB mouse keeps working.**

It targets **I2C HID touchpads** (Synaptics, ELAN, and others). These are found in most laptops since about 2017 from Lenovo, HP, Dell, ASUS, Acer and MSI, on both AMD and Intel platforms.

No drivers are replaced and nothing is downloaded. It only uses built-in Windows tools, it backs up every setting it changes, and one double-click uninstalls it.

---

## Do I have this problem?

You probably do if **all** of these are true:

- The touchpad stops responding completely, but a **USB mouse still works**.
- It happens **after sleep, after locking the screen, after closing the lid**, or occasionally **while you are using it**.
- A **restart usually fixes it**, at least for a while.
- Reinstalling the touchpad driver, updating drivers and "troubleshooters" have **not** fixed it permanently.

Some other symptoms that often come with it:
- In Device Manager, **"I2C HID Device"** disappears, or **"AMD GPIO Controller" / "Intel Serial IO GPIO"** shows **Code 43** (yellow triangle).
- Random freezes or a **DPC_WATCHDOG_VIOLATION** blue screen.

### Check first (read-only, 30 seconds)

Download this repository, then double-click **`Diagnose.cmd`**. It changes nothing and needs no admin rights. It tells you whether your touchpad is an I2C touchpad and whether the failure pattern is present:

```text
## Verdict
STRONG MATCH: the touchpad chain is failing right now or has caused crashes. Install the fix (Install.cmd).
```

For the clearest verdict, run it **right after** the touchpad stops working. It also saves `touchpad-report.md` to your Desktop. The report contains no serial number, user name or computer name, so it's safe to attach to an issue.

---

## Install

1. Download: **Code -> Download ZIP**, then unzip. Or clone the repo:
   ```powershell
   git clone https://github.com/bnabeen/windows-touchpad-sleep-fix.git
   ```
2. Make sure the touchpad is **working** at the moment. If it isn't, restart first.
3. Double-click **`Install.cmd`** and approve the administrator prompt.

The window ends with a verification section. You should see `allow turn off now: False`, two tasks marked `Ready`, and `TOUCHPAD ... status=OK`.

> **"Windows protected your PC" / blocked file?** Files downloaded as a ZIP are marked as coming from the internet. Right-click the ZIP -> **Properties** -> tick **Unblock** -> OK, *before* unzipping. Or run this in PowerShell:
> `Get-ChildItem -Recurse | Unblock-File`

### Options

| Command | What it does |
|---|---|
| `Install.cmd` | Recommended: power fix, automatic recovery and hotkey |
| `Install.cmd -DisableFastStartup` | Also turns off Fast Startup (see [How it works](docs/HOW-IT-WORKS.md#fast-startup)). Use this only if failures continue |
| `Install.cmd -NoPowerFix` | Automatic recovery and hotkey only, without changing the power setting |

---

## What it does

| # | Change | Why |
|---|---|---|
| 1 | Turns **off** "Allow the computer to turn off this device to save power" for the **touchpad only** | The touchpad powers down when idle and sometimes never wakes, so it is "present but dead" |
| 2 | Background task **after every wake from sleep** re-initialises the touchpad | Covers wakes where the touchpad or its GPIO interrupt is not restored |
| 3 | Background task **at boot and every unlock** checks the chain and repairs it only if broken | Covers a failed GPIO controller (Code 43) and a touchpad missing after boot |
| 4 | **Ctrl+Alt+T** hotkey ("Fix Touchpad" in the Start Menu) | Instant manual recovery for the rare drop during use, with no reboot |

The repair sequence is the same one an engineer would run by hand:

```text
GPIO controller in error?   -> restart it          (restores the touchpad's interrupt line)
Touchpad missing?           -> restart its I2C controller and rescan the hardware
Touchpad present but dead?  -> restart the touchpad (fresh HID reset + power-on)
```

Every run writes the state it found **before** repairing to `C:\ProgramData\TouchpadFix\recover.log`. The log is therefore an exact history of how often the underlying fault still happens.

Full technical explanation: **[docs/HOW-IT-WORKS.md](docs/HOW-IT-WORKS.md)**

---

## Everyday use

| You want to | Do this |
|---|---|
| Fix the touchpad right now | Press **Ctrl+Alt+T**, then **Alt+Y** at the admin prompt |
| See status and history | Double-click **`Status.cmd`** |
| Check it's still a match | Double-click **`Diagnose.cmd`** |
| Remove everything | Double-click **`Uninstall.cmd`** |

If Ctrl+Alt+T reports **"NOT recoverable in software"**, cut the power completely:

```powershell
shutdown /s /full /t 0
```

Then unplug the charger, hold the power button for 15-20 seconds, and start the laptop again.

---

## Uninstall

Double-click **`Uninstall.cmd`**. It removes the tasks, the shortcut and the program folder, and **restores your original settings from the backup**. Logs and backups stay in `C:\ProgramData\TouchpadFix` so you have them for reference. Delete that folder if you don't want them.

---

## Verify the fix (recommended)

After installing, try each of these and check the touchpad afterwards:

| Test | Count |
|---|---|
| Lock (Win+L) and unlock, without sleep | 5x |
| Sleep and wake, on charger | 5x |
| Sleep and wake, on battery | 5x |
| Close and open the lid | 2x |
| Full shutdown and start | 2x |
| Hibernate and resume | 1x |

Then open `Status.cmd`. Lines starting with `before:` that show `present=False` or `code=43` are failures the fix caught and repaired.

**If failures are frequent even though the fix repairs them**, the cause is probably below Windows: the touchpad, its ribbon cable or the board. Run your manufacturer's hardware diagnostics and use the log as evidence for a warranty claim. See [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md).

---

## Safety

- **Changes:** one device power setting, two scheduled tasks and one Start Menu shortcut. All are listed above and all are undone by `Uninstall.cmd`.
- **Doesn't change:** drivers, BIOS/UEFI, security features, other devices.
- **Backups:** `.reg` exports and the original values go to `C:\ProgramData\TouchpadFix\backup`. A restore point is created when Windows allows one.
- **Code you can read:** plain PowerShell, about 500 lines in [`src/`](src). Please read it before running it. The tasks run as SYSTEM so they can restart devices without prompts, and they only run the script in `C:\Program Files\TouchpadFix`, which needs admin rights to modify.

## Requirements

- Windows 10 version 2004 (build 19041) or newer, or Windows 11
- An I2C HID touchpad (`Diagnose.cmd` checks this)
- Administrator rights to install

## Not covered

- **PS/2, SMBus (Synaptics RMI4/SMBus) and USB touchpads.** `Diagnose.cmd` reports "does NOT apply".
- A touchpad that has been **switched off** with a function key (often F6 or Fn+F6) or in Settings -> Bluetooth & devices -> Touchpad.
- Physical damage.

## Tested on

| Laptop | CPU / platform | Touchpad | Result |
|---|---|---|---|
| Lenovo ThinkBook 15 G3 ACL (21A4) | AMD Ryzen 7 5700U, S3 sleep | Synaptics SYNA2BA6 (I2C) | Integration test 48/48 pass (install, tasks as SYSTEM, uninstall/restore, reinstall). Real sleep/lock cycles in progress. See the [case study](docs/case-studies/lenovo-thinkbook-15-g3-acl.md) |

**Has it worked (or not) on your laptop?** Open an issue using the *Touchpad report* template and attach your `touchpad-report.md`. Each report helps extend this table.

## Contributing

Issues and pull requests are welcome. Please:
- Run `.\tests\Run-Tests.ps1` (no admin, changes nothing). Before a release, also run the admin integration test and the real-world checklist. See [docs/TESTING.md](docs/TESTING.md).
- Attach the output of `Diagnose.cmd` to bug reports.
- Keep changes reversible by `Uninstall.cmd`, with no driver installs or BIOS changes.
- Test on Windows PowerShell 5.1, which ships with Windows. PowerShell 7 isn't required.

## License

[MIT](LICENSE)

## Disclaimer

Provided as-is, without warranty. Not affiliated with Lenovo, Microsoft, AMD, Intel, Synaptics or ELAN. Product names are trademarks of their owners.
