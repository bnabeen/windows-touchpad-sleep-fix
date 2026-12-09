<#
  Runs the unit + repository test suites (no admin needed, changes nothing).
  For the full install/uninstall cycle run tests\Invoke-IntegrationTest.ps1 as administrator.
#>
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module Pester -ErrorAction Stop
$result = Invoke-Pester -Script @(
    (Join-Path $here 'TouchpadFix.Tests.ps1'),
    (Join-Path $here 'Repository.Tests.ps1')
) -PassThru
Write-Host ("`nPassed: {0}  Failed: {1}  Skipped: {2}" -f $result.PassedCount, $result.FailedCount, $result.SkippedCount) `
    -ForegroundColor $(if ($result.FailedCount) { 'Red' } else { 'Green' })
exit $result.FailedCount
