# qm-doctor.ps1 - read-only readiness check of a project. Prints only what is off; last line is "ready" or "not ready: <n> to fix".
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/qm-doctor.ps1 -Project <dir> [-HerdrExe herdr] [-ClaudeExe claude]
# FIX: lines make it exit 1; INFO: lines never do. Writes nothing anywhere.
param([Parameter(Mandatory = $true)][string]$Project, [string]$HerdrExe = 'herdr', [string]$ClaudeExe = 'claude')
$ErrorActionPreference = 'Stop'
$script:fix = 0; $script:rc = 0
function Fix([string]$m) { $script:fix++; Write-Output "FIX: $m" }
function Info([string]$m) { Write-Output "INFO: $m" }
# native call: $null if the exe is missing, else stdout text; exit code in $script:rc; stderr dropped
function Nx([string]$exe, [string[]]$a) {
    if (-not (Get-Command $exe -ErrorAction SilentlyContinue)) { return $null }
    $ErrorActionPreference = 'Continue'
    $o = & $exe @a 2>$null | Out-String
    $script:rc = $LASTEXITCODE
    return $o
}
function Ver([string]$text) { if ($text -match '(\d+\.\d+\.\d+)') { return [version]$Matches[1] } return $null }

$dir = $Project
if ($env:HERDR_ENV -ne '1') { Fix 'not inside Herdr (HERDR_ENV is not 1): start the first mate from a Herdr pane' }
$v = $null; $o = Nx $HerdrExe '--version'
if ($null -eq $o) { Fix 'herdr not found' } else { $v = Ver $o; if ($null -eq $v -or $v -lt [version]'0.9.5') { Fix "herdr $v is older than 0.9.5 (or version unreadable): update herdr" } }
$o = Nx $ClaudeExe '--version'
if ($null -ne $o) { $v = Ver $o; if ($null -eq $v -or $v -lt [version]'2.1.337') { Info "claude $v is older than 2.1.337 (or unknown)" } }

$git = $false
if (-not (Test-Path -LiteralPath $dir -PathType Container)) { Fix "project folder not found: $dir" }
else {
    $o = Nx git ("-C", $dir, "rev-parse", "--is-inside-work-tree")
    $git = ($script:rc -eq 0 -and $o -match 'true')
    if (-not $git) { Fix "$dir is not a git repo: run git init" }
}
if ($git) {
    $null = Nx git ("-C", $dir, "check-ignore", "-q", ".firstmate/x")
    if ($script:rc -ne 0) { Fix '.firstmate/ is not ignored by git: add .firstmate/ to .git/info/exclude' }
}
$crew = Join-Path $dir '.firstmate\crew.md'
if ((Test-Path -LiteralPath $crew -PathType Leaf) -and -not (Select-String -LiteralPath $crew -Pattern '^##\s+Protected files' -Quiet)) { Fix '.firstmate/crew.md has no "## Protected files" section' }

# hooks (.claude/settings.json): walk hooks -> event -> [ { hooks: [ { command } ] } ]; only our own two scripts are checked
$cmds = @(); $set = Join-Path $dir '.claude\settings.json'
if (Test-Path -LiteralPath $set -PathType Leaf) {
    try {
        $cfg = Get-Content -LiteralPath $set -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($cfg -and $cfg.hooks) { foreach ($ev in $cfg.hooks.PSObject.Properties) { foreach ($e in @($ev.Value)) { foreach ($h in @($e.hooks)) { if ($h.command) { $cmds += [string]$h.command } } } } }
    } catch { Info "$set is not valid JSON: cannot check hooks" }
}
$ours = @($cmds | Where-Object { $_ -match 'qm-context\.ps1|protect\.ps1' })
if (-not ($cmds | Where-Object { $_ -match 'qm-context\.ps1' })) { Info "handoff hooks missing: run scripts/install-handoff.ps1 -Project $dir" }
foreach ($c in $ours) {
    $p = $null
    if ($c -match '-File\s+"([^"]+)"') { $p = $Matches[1] } elseif ($c -match '(\S+\.ps1)') { $p = $Matches[1] }
    if ($p -and $p -notmatch '[$%]' -and -not (Test-Path -LiteralPath $p)) { Info "hook path missing: $p" }
}
if (-not (Test-Path -LiteralPath (Join-Path $dir '.firstmate\guard\protect.ps1') -PathType Leaf)) { Info 'guard not installed (offer guard/install.ps1)' }
foreach ($f in 'VISION.md', '.firstmate\crew.md', '.firstmate\HANDOFF.md') {
    if (-not (Test-Path -LiteralPath (Join-Path $dir $f))) { Info ('first voyage: ' + ($f.Replace('\', '/')) + ' will be created at intake') }
}
if ($git) { $b = (Nx git ("-C", $dir, "branch", "--show-current")).Trim(); if (-not $b) { $b = '(detached)' }; Info "branch: $b" }

if ($script:fix -eq 0) { Write-Output 'ready'; exit 0 }
Write-Output "not ready: $($script:fix) to fix"; exit 1
