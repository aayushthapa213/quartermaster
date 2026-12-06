# run-all.ps1 - runs every tests/test-*.ps1 as a child process; prints one line per suite and ALL PASS or FAILED: <names> (exit 1).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests/run-all.ps1
# Pass/fail is the child's exit code; the line shown is its last passed/failed line (else its last line).
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$failed = @()
foreach ($f in (Get-ChildItem -LiteralPath $here -Filter 'test-*.ps1' | Sort-Object Name)) {
    $name = $f.BaseName -replace '^test-', ''
    $ErrorActionPreference = 'Continue'   # child stderr (expected error text in some suites) is dropped, not turned into an error
    $out = @(& powershell -NoProfile -ExecutionPolicy Bypass -File $f.FullName 2>$null | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
    $rc = $LASTEXITCODE
    $last = @($out | Where-Object { $_ -match '(?i)passed|failed' } | Select-Object -Last 1)
    if (-not $last) { $last = @($out | Select-Object -Last 1) }
    Write-Output ("${name}: " + $(if ($last) { $last[0] } else { "(no output) exit $rc" }))
    if ($rc -ne 0) { $failed += $name }
}
if ($failed.Count) { Write-Output ('FAILED: ' + ($failed -join ', ')); exit 1 }
Write-Output 'ALL PASS'
