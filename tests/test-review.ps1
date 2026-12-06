# Tests for qm-review.ps1 against a native fake herdr (.cmd shim). Temp projects only; no real agents.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-review.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$skill = Split-Path -Parent $here
$sdir = Join-Path $skill 'scripts'
$root = Join-Path ([IO.Path]::GetTempPath()) ('qmrev-' + [guid]::NewGuid().ToString('N'))
$utf8 = New-Object Text.UTF8Encoding($false)
New-Item -ItemType Directory -Force $root | Out-Null
$fail = 0; $n = 0
function W($p, $t) { New-Item -ItemType Directory -Force (Split-Path -Parent $p) | Out-Null; [IO.File]::WriteAllText($p, $t, $utf8) }
function Rt($p) { [IO.File]::ReadAllText($p, $utf8) }
function Check($name, $ok, $info) { $script:n++; if ($ok) { Write-Host "ok   $name" } else { $script:fail++; Write-Host "FAIL $name : $info" } }

# fake herdr: logs argv to $env:FAKE_LOG, canned output from files next to it; on `tab close` it logs whether the archive file already exists
$fake = Join-Path $root 'fake'
W "$fake\herdr.cmd" "@powershell -NoProfile -ExecutionPolicy Bypass -File `"%~dp0fake.ps1`" %*`r`n"
W "$fake\fake.ps1" @'
$d = Split-Path -Parent $MyInvocation.MyCommand.Path
Add-Content -LiteralPath $env:FAKE_LOG -Encoding UTF8 -Value ('CMD ' + ($args -join ' '))
$k = "$($args[0]) $($args[1])"
if ($k -eq 'tab close') { $e = @(Get-ChildItem -LiteralPath $env:FAKE_ARCH -Filter 'reviewer-*.txt' -ErrorAction SilentlyContinue).Count -gt 0; Add-Content -LiteralPath $env:FAKE_LOG -Encoding UTF8 -Value ('ARCHIVE_EXISTS ' + $e) }
$f = switch ($k) { 'agent list' { 'agents.json' } 'agent get' { 'get.json' } 'tab create' { 'tab.json' } 'agent read' { 'read.txt' } default { $null } }
if ($f -and (Test-Path "$d\$f")) { Get-Content -Raw "$d\$f" }
'@
$env:FAKE_LOG = Join-Path $root 'argv.log'
$env:HERDR_WORKSPACE_ID = 'wTest'
$herdr = Join-Path $fake 'herdr.cmd'
function Fk($f, $t) { W "$fake\$f" $t }
function Reset() {
    Remove-Item -ErrorAction SilentlyContinue $env:FAKE_LOG
    Fk 'agents.json' '{"id":"x","result":{"agents":[{"name":"fm-other","tab_id":"w1:t9"}]}}'
    Fk 'get.json' '{"id":"x","result":{"agent":{"name":"fm-assistant","agent_status":"working","interactive_ready":true}}}'
    Fk 'tab.json' '{"id":"x","result":{"root_pane":{"pane_id":"wB:p2"},"tab":{"tab_id":"wB:t2"}}}'
    Fk 'read.txt' "reviewer transcript line one`nREVIEW DONE`n"
}
function Log() { if (Test-Path $env:FAKE_LOG) { Rt $env:FAKE_LOG } else { '' } }
function Qr($a) { $o = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $sdir 'qm-review.ps1') @a -HerdrExe $herdr 2>$null; $script:rc = $LASTEXITCODE; (@($o) -join "`n").Trim() }
function Br($a) { $o = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $sdir 'qm-brief.ps1') @a 2>$null; $script:rc = $LASTEXITCODE; (@($o) -join "`n").Trim() }
function Lint($p, $slug, $final) { $a = @($slug, '-Project', $p); if ($final) { $a += '-Final' }; $o = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $sdir 'qm-lint-brief.ps1') @a 2>$null; $script:lrc = $LASTEXITCODE; @($o) }
function Proj() { $p = Join-Path $root ('p ' + [guid]::NewGuid().ToString('N').Substring(0, 5)); New-Item -ItemType Directory -Force $p | Out-Null; W "$p\.firstmate\crew.md" "# Crew`n## Protected files`n- SKILL.md`n"; $p }
function Brief($p, $slug) {   # a lint-clean brief from qm-brief, placeholders filled
    $null = Br @('new', $slug, '-Project', $p); $f = "$p\.firstmate\briefs\$slug.md"
    W $f ((Rt $f) -replace '(?m)^<the captain.s ask[^\r\n]*', 'Build the thing.' -replace '(?m)^<exactly what[^\r\n]*', 'Do X only.' -replace '(?m)^<concrete checks[^\r\n]*', '- file exists'); $f
}
function Nl($t) { $t -replace "`r`n", "`n" }   # compare content independent of line endings; EOL itself is asserted separately
function Advice($f) { $m = [regex]::Match((Rt $f), "(?ms)^## Assistant's advice\r?\n(.*?)^## "); Nl $m.Groups[1].Value }

# --- start
Reset; $p = Proj; $null = Br @('new', 'raw', '-Project', $p)
$r = Qr @('start', 'raw', '-Project', $p)
Check 'start refuses on LINT lines (printed)' ($rc -eq 1 -and ($r -split "`n" | Where-Object { $_ -match 'LINT: unfilled placeholder' }).Count -eq 3 -and (Log) -eq '') "[$r] rc=$rc"
Check 'start refused: no prompt file written' (-not (Test-Path "$p\.firstmate\briefs\review-raw.txt")) 'file'
$r = Qr @('start', 'Bad_Slug', '-Project', $p); Check 'start refuses bad slug' ($rc -eq 1 -and $r -like 'refused:*slug*') "[$r] rc=$rc"

Reset; $p = Proj; $fa = Brief $p 'one'; $fb = Brief $p 'two'
$r = Qr @('start', 'one', 'two', '-Project', $p)
$pf = "$p\.firstmate\briefs\review-one.txt"
$pt = if (Test-Path $pf) { Rt $pf } else { '' }
Check 'start ok: <=3 lines, dispatched + limit + board' ($rc -eq 0 -and @($r -split "`n").Count -le 3 -and $r -match '(?m)^dispatched fm-assistant' -and $r -match '(?m)^board: one, two in-review' -and $r -match '(?m)^limit: 20 min; wait: herdr agent wait fm-assistant') "[$r] rc=$rc"
Check 'prompt has absolute paths: crew, both briefs, both review files' ($pt.Contains("$p\.firstmate\crew.md") -and $pt.Contains("$p\.firstmate\briefs\one.md") -and $pt.Contains("$p\.firstmate\briefs\two.md") -and $pt.Contains("$p\.firstmate\reviews\<slug>.md") -and $pt -match 'VERDICT: go` , ?|VERDICT: go`' -and $pt -match 'REVIEW DONE') $pt
Check 'prompt: no VISION.md path when absent' (-not $pt.Contains("$p\VISION.md")) $pt
$lg = Log
Check 'dispatched through fake herdr as the reviewer' ($lg -match 'CMD agent start fm-assistant' -and $lg -match 'CMD tab create .*--label fm:assistant' -and $lg -match [regex]::Escape("review-one.txt")) $lg
$bl = Rt "$p\.firstmate\backlog.md"
Check 'board: both slugs in-review' ($bl -match '\[in-review\] one' -and $bl -match '\[in-review\] two') $bl
W "$p\VISION.md" "# v`n"; Reset
$null = Qr @('start', 'one', '-Project', $p); Check 'prompt names VISION.md when present' ((Rt $pf).Contains("$p\VISION.md")) (Rt $pf)
# dispatch refused (agent already exists): refusal passed through, exit 1, board NOT touched
Reset; Fk 'agents.json' '{"id":"x","result":{"agents":[{"name":"fm-assistant","tab_id":"w1:t5"}]}}'
$p2 = Proj; $null = Brief $p2 'three'
$r = Qr @('start', 'three', '-Project', $p2)
Check 'dispatch refusal passed through, exit 1' ($rc -eq 1 -and $r -eq 'refused assistant: agent fm-assistant already exists') "[$r] rc=$rc"
Check 'refused dispatch leaves no in-review' (-not (Test-Path "$p2\.firstmate\backlog.md") -or (Rt "$p2\.firstmate\backlog.md") -notmatch 'in-review') 'board'
# a 5th dispatch line (b2-land) in any order must not break the 3-line cap: stub dispatch, real everything else
$st = Join-Path $root 'stubscripts'; New-Item -ItemType Directory -Force $st | Out-Null
foreach ($s in 'qm-review.ps1', 'qm-lint-brief.ps1', 'qm-board.ps1') { Copy-Item (Join-Path $sdir $s) $st }
W "$st\qm-dispatch.ps1" "param([string]`$Slug, [switch]`$Reviewer, [string]`$PromptFile, [string]`$Project, [string]`$HerdrExe)`nWrite-Output 'handoff refreshed: x'`nWrite-Output 'dispatched fm-assistant (opus) tab t pane p'`nWrite-Output 'cwd c (no worktree)'`nWrite-Output 'handoff note'`nWrite-Output 'limit: 20 min; wait: herdr agent wait fm-assistant --until done --timeout 1200000'`n"
$p3 = Proj; $null = Brief $p3 'four'
$o = & powershell -NoProfile -ExecutionPolicy Bypass -File "$st\qm-review.ps1" start four -Project $p3 2>$null
Check 'start picks dispatch lines by prefix; <=3 lines' ($LASTEXITCODE -eq 0 -and @($o).Count -eq 3 -and $o[0] -like 'dispatched*' -and $o[2] -like 'limit:*') ($o -join ' | ')

# --- fold
$rev = @'
VERDICT: change
1. First point with `backticks`, $HOME and a | pipe.
   Second line of item one: "quoted" text.
2. Item two, one line.
   3.2 risk-gate continuation stays inside item two
3. Item three, one line.
4. Item four.

Free text after a blank line is not advice.
## First mate
old note
'@
$rev = $rev -replace "`r`n", "`n"   # here-string fixtures follow the checkout's line endings (autocrlf); pin to LF, FoldProj makes the CRLF variant
function FoldProj($rv, $eol) {
    $p = Proj; $b = Brief $p 'f'
    if ($eol -eq 'crlf') { W $b ((Rt $b) -replace "`n", "`r`n"); $rv = $rv -replace "`r?`n", "`r`n" }
    W "$p\.firstmate\reviews\f.md" $rv; $p
}
foreach ($eol in 'lf', 'crlf') {
Write-Host "--- fold with $eol files"
$p = FoldProj $rev $eol
$r = Qr @('fold', 'f', '-Agree', '1,3', '-Project', $p)
$adv = Advice "$p\.firstmate\briefs\f.md"
$exp = "Agreed by the first mate; these override the Spec where they differ. Accepted 1,3.`n1. First point with ``backticks``, `$HOME and a | pipe.`n   Second line of item one: `"quoted`" text.`n3. Item three, one line.`n"
Check 'fold 1,3: exactly items 1 and 3, verbatim, 2-line item whole' ($r -eq 'folded 2 of 4 points; lint ok' -and $rc -eq 0 -and $adv -eq $exp) "[$r] rc=$rc adv=[$adv]"
$rt = Nl (Rt "$p\.firstmate\reviews\f.md")
$bt0 = Rt "$p\.firstmate\briefs\f.md"; $rt0 = Rt "$p\.firstmate\reviews\f.md"
if ($eol -eq 'crlf') { Check 'CRLF files stay CRLF (brief and review, no bare LF)' (([regex]::Matches($bt0, "(?<!`r)`n")).Count -eq 0 -and ([regex]::Matches($rt0, "(?<!`r)`n")).Count -eq 0 -and $rt0.EndsWith("## First mate`r`nAccepted 1,3.`r`n")) $rt0 }
else { Check 'LF files stay LF (no CR anywhere)' ($bt0 -notmatch "`r" -and $rt0 -notmatch "`r") 'cr' }
Check 'fold appends First mate note to the review' ($rt.EndsWith("`n## First mate`nAccepted 1,3.`n") -and $rt.Contains("## First mate`nold note")) $rt
$r = Qr @('fold', 'f', '-Agree', 'all', '-Project', $p); Check 'second fold refused (already folded)' ($rc -eq 1 -and $r -like 'refused:*already folded*') "[$r] rc=$rc"
Check 'refused fold changed nothing' ((Advice "$p\.firstmate\briefs\f.md") -eq $exp -and (Nl (Rt "$p\.firstmate\reviews\f.md")) -eq $rt) 'changed'

$p = FoldProj $rev $eol
$r = Qr @('fold', 'f', '-Agree', 'all', '-Note', '4: kept as is', '-Project', $p); $adv = Advice "$p\.firstmate\briefs\f.md"
Check 'fold all: 4 items, -Note on the Agreed line' ($r -eq 'folded 4 of 4 points; lint ok' -and $adv.StartsWith("Agreed by the first mate; these override the Spec where they differ. All 4 accepted; 4: kept as is.`n1. First") -and $adv.Contains("2. Item two, one line.`n   3.2 risk-gate continuation stays inside item two`n3. Item three") -and $adv -notmatch 'Free text|old note') "[$r] [$adv]"
Check 'review note for all + Note' ((Nl (Rt "$p\.firstmate\reviews\f.md")).EndsWith("## First mate`nAll accepted. 4: kept as is`n")) (Rt "$p\.firstmate\reviews\f.md")

$p = FoldProj $rev $eol
$r = Qr @('fold', 'f', '-Agree', '1-2,4', '-Project', $p); $adv = Advice "$p\.firstmate\briefs\f.md"
Check 'fold ranges 1-2,4' ($r -eq 'folded 3 of 4 points; lint ok' -and $adv.Contains('Accepted 1,2,4.') -and $adv -match '(?m)^4\. Item four\.$' -and $adv -notmatch 'Item three') "[$r] [$adv]"

$p = FoldProj $rev $eol
$r = Qr @('fold', 'f', '-Agree', 'none', '-Project', $p); $adv = Advice "$p\.firstmate\briefs\f.md"
$l = Lint $p 'f' $true
Check 'fold none: the no-parentheses line, lint -Final passes' ($r -eq 'folded 0 of 4 points; lint ok' -and $adv.Contains("`nNone accepted; the first mate's reasons are in the review file.`n") -and $adv -notmatch '(?m)^\(' -and $lrc -eq 0) "[$r] [$adv] $($l -join '|')"
Check 'review note for none' ((Nl (Rt "$p\.firstmate\reviews\f.md")).EndsWith("## First mate`nNone accepted.`n")) (Rt "$p\.firstmate\reviews\f.md")

# refusals leave both files untouched
$p = FoldProj $rev $eol; $b0 = Rt "$p\.firstmate\briefs\f.md"
foreach ($bad in '5', '0', '1-9', '3-1', 'x', ' ', '1;2') {
    $r = Qr @('fold', 'f', '-Agree', $bad, '-Project', $p)
    Check "refused -Agree [$bad]" ($rc -eq 1 -and $r -like 'refused:*' -and (Rt "$p\.firstmate\briefs\f.md") -eq $b0) "[$r] rc=$rc"
}
$r = Qr @('fold', 'f', '-Project', $p); Check 'refused: -Agree missing' ($rc -eq 1 -and $r -like 'refused:*-Agree*') "[$r] rc=$rc"
$p = FoldProj "VERDICT: go`n1) paren style`n2) second`n" $eol; $r = Qr @('fold', 'f', '-Agree', 'all', '-Project', $p)
Check 'refused: reviewer used 1) (no items)' ($rc -eq 1 -and $r -like 'refused:*no numbered*') "[$r] rc=$rc"
$p = FoldProj "VERDICT: go`n1. a`n3. c`n" $eol; $r = Qr @('fold', 'f', '-Agree', '1', '-Project', $p)
Check 'refused: gap in numbering' ($rc -eq 1 -and $r -like 'refused:*1..2*') "[$r] rc=$rc"
$p = FoldProj "1. a`n2. b`n" $eol; $r = Qr @('fold', 'f', '-Agree', 'all', '-Project', $p)
Check 'refused: no VERDICT line' ($rc -eq 1 -and $r -like 'refused:*VERDICT*') "[$r] rc=$rc"
$p = Proj; $null = Brief $p 'f'; $r = Qr @('fold', 'f', '-Agree', 'all', '-Project', $p); Check 'refused: no review file' ($rc -eq 1 -and $r -like 'refused:*no review*') "[$r] rc=$rc"
}

# CRLF brief keeps CRLF; LF stays LF
$p = FoldProj $rev 'crlf'; $r = Qr @('fold', 'f', '-Agree', '1,3', '-Project', $p); $bt = Rt "$p\.firstmate\briefs\f.md"
Check 'CRLF brief: inserted lines are CRLF, no bare LF' ($r -like 'folded 2 of 4*' -and ([regex]::Matches($bt, "(?<!`r)`n")).Count -eq 0 -and $bt.Contains("Accepted 1,3.`r`n1. First point")) "[$r]"
$p = FoldProj $rev 'lf'; $null = Qr @('fold', 'f', '-Agree', '1', '-Project', $p); Check 'LF brief stays LF' ((Rt "$p\.firstmate\briefs\f.md") -notmatch "`r") 'cr'

# the real review text (11 items, long quoting lines) when it exists on this machine
$real = 'C:\Users\Student\.claude\skills\quartermaster\.firstmate\reviews\b1-fixes.md'
if (Test-Path $real) {
    $p = FoldProj (Rt $real) 'lf'
    $lines = [regex]::Split((Rt $real), '\r?\n'); $want = @(); foreach ($l in $lines[1..($lines.Count - 1)]) { if ($l -eq '') { break }; $want += $l }
    $r = Qr @('fold', 'f', '-Agree', 'all', '-Project', $p); $adv = Advice "$p\.firstmate\briefs\f.md"
    Check 'real b1-fixes review: all 11 items copied verbatim' ($r -eq 'folded 11 of 11 points; lint ok' -and $want.Count -eq 11 -and $adv.EndsWith(($want -join "`n") + "`n")) "[$r]"
    $p = FoldProj (Rt $real) 'lf'; $r = Qr @('fold', 'f', '-Agree', '1-7,9,10', '-Project', $p)
    Check 'real review: 1-7,9,10 -> 9 points' ($r -eq 'folded 9 of 11 points; lint ok') "[$r]"
} else { Write-Host 'skip real b1-fixes review (not on this machine)' }

# --- close
Reset; $p = Proj; $arch = "$p\.firstmate\archive"; $env:FAKE_ARCH = $arch
Fk 'agents.json' '{"id":"x","result":{"agents":[{"name":"fm-other","tab_id":"w1:t9"}]}}'
$r = Qr @('close', '-Project', $p); Check 'close: no reviewer running' ($r -eq 'no reviewer running' -and $rc -eq 0 -and (Log) -notmatch 'tab close') "[$r] rc=$rc"
Fk 'agents.json' '{"id":"x","result":{"agents":[{"name":"fm-assistant","tab_id":"w1:t5"}]}}'
W "$p\.firstmate\limits.json" '{"fm-assistant":{"limit_min":20,"started_utc":"2026-12-06T10:00:00Z"},"fm-keep":{"limit_min":45,"started_utc":"2026-12-06T10:00:00Z"}}'
$r = Qr @('close', '-Project', $p)
Check 'close: refused while working, nothing closed or saved' ($rc -eq 1 -and $r -like 'refused:*reviewer still working*' -and (Log) -notmatch 'tab close|agent read' -and -not (Test-Path $arch)) "[$r] rc=$rc"
Fk 'get.json' '{"id":"x","result":{"agent":{"name":"fm-assistant","agent_status":"idle"}}}'
Fk 'read.txt' ''
$r = Qr @('close', '-Project', $p)
Check 'close: empty transcript -> refused, tab left open' ($rc -eq 1 -and $r -like 'refused:*transcript is empty*' -and (Log) -notmatch 'tab close' -and (Rt "$p\.firstmate\limits.json") -match 'fm-assistant') "[$r] rc=$rc"
Fk 'read.txt' "reviewer transcript line one`nREVIEW DONE`n"
$r = Qr @('close', '-Project', $p); $lg = Log
$af = @(Get-ChildItem $arch -Filter 'reviewer-*.txt')
Check 'close: archived, then closed the tab' ($r -eq 'reviewer closed (tab w1:t5)' -and $rc -eq 0 -and $af.Count -eq 1 -and $af[0].Name -match '^reviewer-\d{8}-\d{4}\.txt$' -and (Rt $af[0].FullName) -match 'REVIEW DONE' -and $lg -match 'CMD tab close w1:t5' -and $lg -match 'agent read fm-assistant --source recent-unwrapped --lines 400') "[$r] rc=$rc $lg"
Check 'archive existed before tab close' ($lg -match 'ARCHIVE_EXISTS True' -and $lg.IndexOf('agent read') -lt $lg.IndexOf('tab close')) $lg
$lj = Rt "$p\.firstmate\limits.json"
Check 'close: limits entry removed, others kept' ($lj -notmatch 'fm-assistant' -and $lj -match 'fm-keep' -and $lj -match '45' -and @(Get-ChildItem "$p\.firstmate" -Filter '*.tmp').Count -eq 0) $lj
# -Force closes a working reviewer
Reset; Fk 'agents.json' '{"id":"x","result":{"agents":[{"name":"fm-assistant","tab_id":"w1:t5"}]}}'
$r = Qr @('close', '-Force', '-Project', $p); Check 'close -Force closes a working reviewer' ($r -eq 'reviewer closed (tab w1:t5)' -and (Log) -match 'tab close') "[$r]"

Remove-Item -Recurse -Force $root
Write-Host "$($n - $fail)/$n passed"
if ($fail) { exit 1 }
