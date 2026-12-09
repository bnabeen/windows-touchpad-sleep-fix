<#
  Repository hygiene + live READ-ONLY checks on the machine running the tests.
  No admin needed. Nothing on the system is changed.
#>
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$src  = Join-Path $root 'src'
$ps   = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"

# Files that would be published (git-tracked candidates): skip _local, .git and generated output.
$published = Get-ChildItem $root -Recurse -File -Force |
    Where-Object { $_.FullName -notmatch '\\(_local|\.git)\\' -and $_.Name -notmatch '^touchpad-report.*\.md$' }
$scripts = $published | Where-Object Extension -in '.ps1', '.cmd'

Describe 'Scripts are valid for Windows PowerShell 5.1' {
    foreach ($f in $scripts | Where-Object Extension -eq '.ps1') {
        It "$($f.Name) parses without errors" {
            $errors = $null
            [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$errors)
            @($errors).Count | Should Be 0
        }
    }
    foreach ($f in $scripts) {
        It "$($f.Name) is pure ASCII (PS 5.1 reads BOM-less files as ANSI)" {
            @([IO.File]::ReadAllBytes($f.FullName) | Where-Object { $_ -gt 127 }).Count | Should Be 0
        }
        It "$($f.Name) uses CRLF line endings (cmd.exe needs them)" {
            $t = [IO.File]::ReadAllText($f.FullName)
            ([regex]::Matches($t, "(?<!`r)`n")).Count | Should Be 0
        }
    }
}

Describe 'Safety rules (shipped code only; the tests themselves name the forbidden patterns)' {
    $code = ($scripts | Where-Object { $_.FullName -notmatch '\\tests\\' } | ForEach-Object { Get-Content $_.FullName -Raw }) -join "`n"
    It 'downloads nothing (no web requests)' {
        $code | Should Not Match 'Invoke-WebRequest|Invoke-RestMethod|Net\.WebClient|DownloadString|DownloadFile|Start-BitsTransfer|curl\.exe|wget'
    }
    It 'never evaluates dynamic code' {
        $code | Should Not Match '\bInvoke-Expression\b|\biex\b'
    }
    It 'never installs, removes or disables drivers or devices' {
        $code | Should Not Match '/add-driver|/delete-driver|/remove-device|/disable-device|Disable-PnpDevice|devcon'
    }
    It 'never touches BIOS, boot configuration or security settings' {
        $code | Should Not Match 'bcdedit|Set-MpPreference|DisableAntiSpyware|EnableLUA|Set-ExecutionPolicy'
    }
    It 'only uses -ExecutionPolicy Bypass per process, never changes the machine policy' {
        $code | Should Not Match 'Set-ExecutionPolicy'
    }
}

Describe 'No personal data in published files' {
    $text = ($published | ForEach-Object { Get-Content $_.FullName -Raw -ErrorAction SilentlyContinue }) -join "`n"
    $serial = (Get-CimInstance Win32_BIOS).SerialNumber
    It 'contains no BIOS serial number of this machine' {
        if ($serial -and $serial.Trim().Length -ge 4) { $text.Contains($serial.Trim()) | Should Be $false }
    }
    It 'contains no user name of this machine' { $text -match "\b$([regex]::Escape($env:USERNAME))\b" | Should Be $false }
    It 'contains no computer name of this machine' { $text.Contains($env:COMPUTERNAME) | Should Be $false }
    It 'contains no personal user-profile paths' { $text -match 'C:\\Users\\(?!<)[A-Za-z0-9._-]+\\' | Should Be $false }
    It 'contains no e-mail addresses' { $text -match '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' | Should Be $false }
}

Describe 'Package consistency' {
    It 'every file the installer copies exists in src' {
        $inst = Get-Content (Join-Path $src 'Install-TouchpadFix.ps1') -Raw
        $m = [regex]::Match($inst, "foreach \(\`$f in ([^)]+)\)")
        $m.Success | Should Be $true
        foreach ($name in ($m.Groups[1].Value -split ',' | ForEach-Object { $_.Trim(" '") })) {
            Test-Path (Join-Path $src $name) | Should Be $true
        }
    }
    It 'every .cmd launcher points at a script that exists' {
        foreach ($c in Get-ChildItem $root -Filter *.cmd) {
            foreach ($m in [regex]::Matches((Get-Content $c.FullName -Raw), '%~dp0(src\\[\w.-]+\.ps1)')) {
                Test-Path (Join-Path $root $m.Groups[1].Value) | Should Be $true
            }
        }
    }
    It 'every relative link in the Markdown docs resolves' {
        foreach ($md in $published | Where-Object Extension -eq '.md') {
            foreach ($m in [regex]::Matches((Get-Content $md.FullName -Raw), '\]\((?!https?:|#|mailto:)([^)#\s]+)')) {
                $target = Join-Path $md.DirectoryName ($m.Groups[1].Value -replace '/', '\')
                if (-not (Test-Path $target)) { throw "$($md.Name): broken link $($m.Groups[1].Value)" }
            }
        }
    }
    It 'version in the code matches the newest CHANGELOG entry' {
        . (Join-Path $src 'TouchpadFix.Common.ps1')
        $cl = Get-Content (Join-Path $root 'CHANGELOG.md') -Raw
        [regex]::Match($cl, '## (\d+\.\d+\.\d+)').Groups[1].Value | Should Be $script:TouchpadFixVersion
    }
    It 'uninstaller removes exactly what the installer creates (tasks, shortcut, program folder)' {
        $u = Get-Content (Join-Path $src 'Uninstall-TouchpadFix.ps1') -Raw
        $u | Should Match ([regex]::Escape("TaskPath '\TouchpadFix\'"))
        $u | Should Match 'Fix Touchpad\.lnk'
        $u | Should Match "ProgramFiles 'TouchpadFix'"
        $u | Should Match 'AllowTurnOffBefore'
        $u | Should Match 'HiberbootBefore'
    }
}

Describe 'Live read-only run on this machine' {
    $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
                 [Security.Principal.WindowsBuiltInRole]::Administrator)

    It 'Recover-Touchpad -Mode Status runs, reports both devices and exits 0' {
        $out = & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $src 'Recover-Touchpad.ps1') -Mode Status
        $LASTEXITCODE | Should Be 0
        ($out -join "`n") | Should Match 'before: TOUCHPAD = '
    }
    if (-not $isAdmin) {
        It 'Recover-Touchpad -Mode Check refuses without admin (exit 1) and changes nothing' {
            $log = Join-Path $env:ProgramData 'TouchpadFix\recover.log'
            $before = if (Test-Path $log) { (Get-Item $log).Length } else { -1 }
            & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $src 'Recover-Touchpad.ps1') -Mode Check | Out-Null
            $LASTEXITCODE | Should Be 1
            $after = if (Test-Path $log) { (Get-Item $log).Length } else { -1 }
            $after | Should Be $before
        }
    }
    It 'Diagnose-Touchpad writes a report with a verdict and no personal data' {
        $tmp = Join-Path $env:TEMP ("tp-test-{0}.md" -f [guid]::NewGuid())
        try {
            & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $src 'Diagnose-Touchpad.ps1') -OutFile $tmp | Out-Null
            Test-Path $tmp | Should Be $true
            $r = Get-Content $tmp -Raw
            $r | Should Match '## Verdict'
            $s = (Get-CimInstance Win32_BIOS).SerialNumber
            if ($s -and $s.Trim().Length -ge 4) { $r.Contains($s.Trim()) | Should Be $false }
            $r.Contains($env:USERNAME)     | Should Be $false
            $r.Contains($env:COMPUTERNAME) | Should Be $false
        } finally { Remove-Item $tmp -ErrorAction SilentlyContinue }
    }
}
