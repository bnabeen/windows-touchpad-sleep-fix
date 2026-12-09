# Changelog

## Unreleased

- Fixed: the full power-off advice said `shutdown /s /full /t 0`, but `shutdown.exe` has no `/full` switch and only prints its usage text. It now says `shutdown /s /t 0`, which from the command line is already a full (non-hybrid) shutdown.

## 1.0.0 - 2026-12-09

First public release.

- `Diagnose.cmd`: read-only check with a verdict and a privacy-safe Markdown report.
- `Install.cmd`: disables touchpad runtime power-down, adds resume/boot/unlock recovery tasks and the Ctrl+Alt+T hotkey, backs up all settings and creates a restore point.
- Options `-DisableFastStartup` and `-NoPowerFix`.
- `Status.cmd`: current state and recent log.
- `Uninstall.cmd`: full removal with the original settings restored.
- Generic detection: any ACPI HID-over-I2C touchpad (PNP0C50), AMD (ACPI) and Intel (PCI) GPIO/I2C controllers, and language-independent touchpad identification through its HID usage.
- `-Quiet` switch for scripted installs and uninstalls.
- Tests: Pester unit and repository suites (no admin) and an admin integration test of the full lifecycle.
