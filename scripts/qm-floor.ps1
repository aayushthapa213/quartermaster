# qm-floor.ps1 - mechanical shortcut scan of a crewmate's committed work (no paid review needed when clean).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/qm-floor.ps1 <slug> [-Project <dir>] [-Base <branch>]  (default: origin/HEAD, else main, else master)
# Scans `git diff <base>...fm/<slug>`; prints `FLOOR: <file>:<line> <what>` (max 20, then `+N more`), then
# `clean` if none, and a last line `review: needed|optional`. Exit 0 unless git fails (one line, exit 1).
param([Parameter(Mandatory)][string]$Slug, [string]$Project = '.', [string]$Base = '')
$ErrorActionPreference = 'Stop'
$dir = (Resolve-Path -LiteralPath $Project).Path
$br = "fm/$Slug"
function GitOut { $o = & git -c core.quotepath=false -C $dir @args; if ($LASTEXITCODE -ne 0) { Write-Output "floor $Slug`: git failed ($($args -join ' '))"; exit 1 }; return @($o) }
function Probe { $ErrorActionPreference = 'Continue'; $o = & git -C $dir @args 2>$null; if ($LASTEXITCODE -eq 0) { return (@($o) -join '').Trim() }; return '' }
if (-not $Base) {   # origin/HEAD name if that local branch exists, else main, else master
    $oh = (Probe symbolic-ref --short refs/remotes/origin/HEAD) -replace '^origin/', ''
    foreach ($c in @($oh, 'main', 'master')) { if ($c -and (Probe rev-parse --verify --quiet "refs/heads/$c")) { $Base = $c; break } }
    if (-not $Base) { $Base = 'main' }
}
$null = GitOut rev-parse --verify --quiet "$Base^{commit}"
$null = GitOut rev-parse --verify --quiet "$br^{commit}"
$found = New-Object System.Collections.Generic.List[string]
function Add($m) { $found.Add("FLOOR: $m") }

# changed files
$status = GitOut diff --no-color --no-renames --name-status "$Base...$br"
$changed = @(); $deleted = @()
foreach ($l in $status) { $p = $l -split "`t", 2; if ($p.Count -lt 2) { continue }; if ($p[0] -eq 'D') { $deleted += $p[1] } else { $changed += $p[1] }; if ($p[0] -eq 'D') { $changed += $p[1] } }
$testName = '(^|/)(test_[^/]*|[^/]*[._-](test|spec)s?\.[^/]+|[^/]*Tests?\.[^/]+|[^/]*\.Tests\.ps1|tests?/[^/]+|__tests__/[^/]+)$'
foreach ($f in $deleted) { if ($f -match $testName) { Add "$f`:0 test file deleted" } }

# added lines
$rules = @(
    @('test skipped', '\.skip\(|\bxit\(|\bxdescribe\(|\bit\.only\(|\bdescribe\.only\(|@pytest\.mark\.skip|\bIt\b.*\s-Skip\b|\[Ignore\]|\bt\.Skip\('),
    @('suppression', '@ts-ignore|@ts-nocheck|eslint-disable|#\s*type:\s*ignore|#\s*noqa|#pragma warning disable'),
    @('empty catch', 'catch\s*(\([^)]*\))?\s*\{\s*\}|except\s*:\s*pass')
)
$cur = ''; $ln = 0
foreach ($l in (GitOut diff --no-color --no-renames -U0 "$Base...$br")) {
    if ($l -like '+++ b/*') { $cur = $l.Substring(6); continue }
    if ($l -like '+++ *' -or $l -like '--- *') { continue }
    if ($l -match '^@@ -\S+ \+(\d+)') { $ln = [int]$Matches[1]; continue }
    if ($l.StartsWith('+')) {
        foreach ($r in $rules) { if ($l -match $r[1]) { Add "$cur`:$ln $($r[0]): $($l.Substring(1).Trim())" } }
        $ln++
    }
}

# protected files (same rule as qm-lint-brief: escape, * -> [^/]*, case-insensitive)
$prot = @('VISION.md')
$crew = Join-Path $dir '.firstmate\crew.md'
if (Test-Path -LiteralPath $crew) {
    $in = $false
    foreach ($l in (Get-Content -LiteralPath $crew -Encoding UTF8)) {
        if ($l -match '^##\s+Protected files') { $in = $true; continue }
        if ($l -match '^##\s') { $in = $false }
        if ($in -and $l -match '^\s*[-*]\s+(.+?)\s*$') { $prot += $Matches[1].Trim('`', ' ') }
    }
}
$globs = @($prot | ForEach-Object { '^' + ([regex]::Escape($_.Replace('\', '/')) -replace '\\\*', '[^/]*') + '$' })
foreach ($f in ($changed | Select-Object -Unique)) { foreach ($g in $globs) { if ($f -match "(?i)$g") { Add "$f`:0 protected file touched"; break } } }

# files outside the brief
$bf = Join-Path $dir ".firstmate\briefs\$Slug.md"
if (Test-Path -LiteralPath $bf) {
    $txt = Get-Content -LiteralPath $bf -Raw -Encoding UTF8
    $named = @()
    $tld = '(?i)\.(com|org|net|io|dev|ai|app|co)$'   # domains only: never add real file extensions (.sh .py .md .ps1 ...)
    $root = $dir.Replace('\', '/').TrimEnd('/') + '/'
    foreach ($line in ($txt -split "`r?`n")) {
        if ($line -imatch "out of scope|never|do not|don't|not touch|read only|read-only|nothing else") { continue }   # same negation rule as qm-lint-brief
        $cand = @()
        foreach ($m in [regex]::Matches($line, '[^\s`"''()<>,;|]*[\\/][^\s`"''()<>,;|]*\.[A-Za-z0-9]+|`[^`\s]+\.[A-Za-z0-9]+`')) {
            $cand += $m.Value.Trim('`', '.', ':', ')', '*').Replace('\', '/')
        }
        # bare names (no slash): plain words like README.md or qm-floor.ps1, matched by leaf name in any folder
        foreach ($w in ($line -split '[\s`"''()<>,;|]+')) {
            $w = $w.Trim('.', ':', '*', '!', '?')
            if ($w -match '[\\/$\[\]@=]|::|://') { continue }
            if ($w -notmatch '^[\w.-]*[A-Za-z][\w-]*\.[A-Za-z][A-Za-z0-9]{1,4}$') { continue }
            if ($w -match $tld -or $w -cmatch '^[A-Z][a-z]+\.js$') { continue }   # github.com, Node.js
            $cand += $w
        }
        foreach ($p in $cand) {
            if ($p -match '(?i)^\$env:|temp/|^https?:|\.firstmate/') { continue }
            if ($p.StartsWith($root, 'OrdinalIgnoreCase')) { $p = $p.Substring($root.Length) }
            $p = $p.TrimStart('/').TrimStart('.', '/')
            if ($p -match '^[A-Za-z]:') { continue }
            if ($p) { $named += $p }
        }
    }
    $named = @($named | Select-Object -Unique)
    if ($named.Count -gt 0) {
        foreach ($f in ($changed | Select-Object -Unique)) {
            $ok = $false
            foreach ($n in $named) { if ($f -ieq $n -or ($n -notlike '*/*' -and ($f -split '/')[-1] -ieq $n) -or $f.StartsWith($n.TrimEnd('/') + '/', 'OrdinalIgnoreCase')) { $ok = $true; break } }
            if (-not $ok) { Add "$f not named in the brief" }
        }
    }
}

if ($found.Count -eq 0) { Write-Output 'clean'; Write-Output 'review: optional'; exit 0 }
$found | Select-Object -First 20 | ForEach-Object { Write-Output $_ }
if ($found.Count -gt 20) { Write-Output "+$($found.Count - 20) more" }
Write-Output 'review: needed'
