# Testing

There are three layers. Run them in this order before every release.

| Layer | Command | Admin | Changes the PC | What it proves |
|---|---|---|---|---|
| 1. Unit + repository | `.\tests\Run-Tests.ps1` | No | No | Repair decisions, device detection on mocked laptops, script validity, safety and privacy rules |
| 2. Integration | `.\tests\Invoke-IntegrationTest.ps1` | **Yes** | Yes, and ends **installed** | Real install, upgrade, tasks firing as SYSTEM, uninstall restoring settings, Fast Startup round-trip, idempotent reinstall |
| 3. Real-world | Manual checklist below | Yes | No | That the touchpad really survives sleep, lid, lock and power transitions |

## 1. Unit and repository tests

```powershell
.\tests\Run-Tests.ps1
```

This uses Pester 3.4, which ships with Windows 10/11, so nothing needs installing. It covers:

- **Repair decisions** (`Get-NextRepairStep`): healthy, mode A (GPIO Code 43 with the touchpad missing), mode B (touchpad in error), resume runs, missing parents, several GPIO controllers, and guaranteed termination.
- **Device detection on mocked laptops**:
  - a Synaptics touchpad next to an I2C touchscreen
  - an ELAN touchpad on French Windows (language-independent detection)
  - a touchpad that has dropped off the bus, plus a phantom instance
  - a PS/2-only laptop
  - AMD and Intel GPIO/I2C controller names
- **Script validity**: every script parses on PowerShell 5.1, is ASCII-only and uses CRLF line endings.
- **Safety rules**: no downloads, no `Invoke-Expression`, no driver or device removal, no BIOS, boot or security changes.
- **Privacy**: no serial number, user name, computer name, profile path or e-mail address of the test machine in any published file.
- **Consistency**: installer file list, `.cmd` targets, Markdown links, and the version matching the changelog.
- **Live read-only run**: `Status` mode, the non-admin refusal, and the diagnose report verdict and privacy.

The tests are themselves checked by mutation: deliberately breaking the GPIO repair, the resume re-initialisation or the 3010 exit-code handling makes the suite fail.

## 2. Integration test (administrator)

```powershell
# from an ADMIN PowerShell, in the repository folder
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Invoke-IntegrationTest.ps1
```

The touchpad must be working when you start. During the run it pauses for about 2 seconds a few times. The report is saved to `tests\results\` (git-ignored; it contains device IDs only).

| Step | Checks |
|---|---|
| 0 | Touchpad present; records the original power setting and Fast Startup value |
| 1 | Install (or upgrade): tasks, triggers, SYSTEM principal, action paths, files, folder permissions, shortcut hotkey and admin flag, power setting OFF, backup |
| 2 | `Recover -Mode Check` and `-Mode Force` succeed and are logged |
| 3 | Both scheduled tasks are triggered for real, return 0 and log `RESULT: touchpad OK` |
| 4 | Uninstall removes tasks, shortcut and program folder, and **restores the original power setting** |
| 5 | `-DisableFastStartup` turns Fast Startup off; uninstall restores it |
| 6 | Fresh install, reinstall over itself, backup still holds the original value. **Ends installed** |

## 3. Real-world checklist

With the fix installed, do each action, then use the touchpad straight away. Before starting, note the time.

| # | Action | Count | Touchpad worked every time? |
|---|---|---|---|
| 1 | Lock (Win+L), wait 1 min, unlock | 5 | |
| 2 | Sleep (Start -> Power -> Sleep), wait 1 min, wake, on charger | 5 | |
| 3 | The same on battery | 5 | |
| 4 | Close the lid, wait 1 min, open | 2 | |
| 5 | Lock and leave it until it sleeps on its own (idle sleep) | 1 | |
| 6 | Full shutdown (`shutdown /s /full /t 0`) and start | 2 | |
| 7 | Hibernate (`shutdown /h`) and resume | 1 | |
| 8 | Normal use for a full day | 1 | |

Then run `Status.cmd` and compare with the log:

- Each wake from sleep should have a `[Resume]` block ending in `RESULT: touchpad OK`.
- A `before:` line with `present=False` or `code=43` means the underlying fault happened **and was repaired**. Count these lines.
- Any `RESULT: touchpad NOT recoverable` is a failure. Attach `Diagnose.cmd` output and the log to an issue.

A pass means every action left the touchpad working, with no manual Ctrl+Alt+T needed.

## Not tested automatically

- Real S3 / Modern Standby transitions: entering sleep can't be scripted without a wake timer.
- Session unlock triggering: unlocking can't be done by a script.
- Laptops other than the reference machine. Reports from other models are what the issue template is for.
