# Tests for qm-land.ps1: temp git repos (a bare "origin" + a clone), fake agent JSON and a fake herdr on PATH. Scratch dirs only; no real agents or tabs.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-land.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$script = Join-Path (Split-Path -Parent $here) 'scripts\qm-land.ps1'
$root = Join-Path ([IO.Path]::GetTempPath()) ('qmland-t-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$utf8 = New-Object Text.UTF8Encoding($false)
New-Item -ItemType Directory -Force $root | Out-Null
$fail = 0; $n = 0
function W($p, $t) { New-Item -ItemType Directory -Force (Split-Path -Parent $p) | Out-Null; [IO.File]::WriteAllText($p, $t, $utf8) }
function Check($name, $ok, $info) { $script:n++; if ($ok) { Write-Host "ok   $name" } else { $script:fail++; Write-Host "FAIL $name : $info" } }
$env:GIT_AUTHOR_NAME = 't'; $env:GIT_AUTHOR_EMAIL = 't@t'; $env:GIT_COMMITTER_NAME = 't'; $env:GIT_COMMITTER_EMAIL = 't@t'
function G($d) { $ErrorActionPreference = 'Continue'; $o = & git -C $d @args 2>$null; $script:grc = $LASTEXITCODE; return (@($o) -join "`n").Trim() }

# fake herdr first on PATH for every child: logs argv, `agent read` prints text
$fake = Join-Path $root 'fakebin'
W "$fake\herdr.cmd" "@powershell -NoProfile -ExecutionPolicy Bypass -File `"%~dp0fake.ps1`" %*`r`n"
W "$fake\fake.ps1" "Add-Content -LiteralPath `$env:FAKE_LOG -Encoding UTF8 -Value ('CMD ' + (`$args -join ' '))`nif (`$args[0] -eq 'agent' -and `$args[1] -eq 'list') { '{`"result`":{`"agents`":[]}}' }`nif (`$args[0] -eq 'agent' -and `$args[1] -eq 'read') { 'transcript text here' }`n"
$env:FAKE_LOG = Join-Path $root 'herdr.log'
$env:PATH = "$fake;$env:PATH"
function Log { if (Test-Path $env:FAKE_LOG) { [IO.File]::ReadAllText($env:FAKE_LOG) } else { '' } }

# project: bare origin + clone on main with tests/run-all.ps1 (exit code from $rc), branch fm/s in its own worktree
function NewProj($runAllExit, $conflict, $vision) {
    $b = Join-Path $root ('p' + [guid]::NewGuid().ToString('N').Substring(0, 6))
    $origin = "$b\origin.git"; $p = "$b\proj"
    New-Item -ItemType Directory -Force $b | Out-Null
    $null = G $b init --bare -b main origin.git
    $null = G $b clone origin.git proj
    $null = G $p checkout -b main
    W "$p\tests\run-all.ps1" "Write-Output 'suite: 3/3 passed'`nif ($runAllExit -ne 0) { Write-Output 'FAILED: suite'; exit 1 }`nWrite-Output 'ALL PASS'`n"
    W "$p\a.txt" "base`n"; W "$p\VISION.md" "vision`n"
    $null = G $p add -A; $null = G $p commit -m base; $null = G $p push -u origin main
    $wt = "$b\wt-s"
    $null = G $p worktree add $wt -b fm/s
    W "$wt\new.txt" "crew work`n"
    if ($conflict) { W "$wt\a.txt" "crew side`n" }
    if ($vision) { W "$wt\VISION.md" "changed`n" }
    $null = G $wt add -A; $null = G $wt commit -m crew
    if ($conflict) { W "$p\a.txt" "main side`n"; $null = G $p commit -am mainside }
    W "$p\.firstmate\reports\s.md" "STATUS: done`n"
    W "$p\.firstmate\briefs\s.md" "brief`n"
    W "$p\.firstmate\backlog.md" "# Backlog`n- [running] s - fm-s/sonnet - note`n- [done] other - x`n"
    return $p
}
function Run($act, $p, $extra) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script, $act, 's', '-Project', $p) + $extra
    $ErrorActionPreference = 'Continue'; $o = & powershell @a 2>$null; $script:rc = $LASTEXITCODE; $ErrorActionPreference = 'Stop'
    return (@($o) -join "`n").Trim()
}
function WtCount($p) { @(& git -C $p worktree list).Count }
$noAgent = Join-Path $root 'noagent.json'; W $noAgent '{"result":{"agents":[]}}'

# --- check: PASS
$p = NewProj 0 $false $false; $wc = WtCount $p
$r = Run 'check' $p @()
Check 'check PASS clean branch' ($rc -eq 0 -and $r -eq 'PASS tests (ALL PASS); floor clean; vision untouched') "[$r] rc=$rc"
Check 'check PASS: temp worktree gone' ((WtCount $p) -eq $wc -and @(Get-ChildItem $env:TEMP -Directory -Filter 'qmland-*' | Where-Object { $_.Name -notlike 'qmland-t-*' }).Count -eq 0) (G $p worktree list)
Check 'check leaves main untouched' ((G $p status --porcelain --untracked-files=no) -eq '' -and -not (Test-Path "$p\new.txt")) (G $p status --porcelain)

# --- check: tests fail
$p = NewProj 1 $false $false; $wc = WtCount $p
$r = Run 'check' $p @()
Check 'check FAIL when run-all exits 1' ($rc -eq 1 -and $r -like 'FAIL tests*FAILED*' -and @($r -split "`n").Count -le 3) "[$r] rc=$rc"
Check 'check FAIL tests: worktree count unchanged' ((WtCount $p) -eq $wc) (G $p worktree list)

# --- check: conflict
$p = NewProj 0 $true $false; $wc = WtCount $p
$r = Run 'check' $p @()
Check 'check FAIL on merge conflict' ($rc -eq 1 -and $r -eq 'FAIL merge conflict with main') "[$r] rc=$rc"
Check 'check conflict: temp worktree gone' ((WtCount $p) -eq $wc -and (G $p worktree prune) -eq '') (G $p worktree list)

# --- check: VISION.md changed
$p = NewProj 0 $false $true
$r = Run 'check' $p @()
Check 'check FAIL when VISION.md changed' ($rc -eq 1 -and $r -like 'FAIL vision changed*') "[$r] rc=$rc"

# --- check: Test command from crew.md, and no tests
$p2 = NewProj 0 $false $false
$null = G $p2 rm -q tests/run-all.ps1; $null = G $p2 commit -m norun
$r = Run 'check' $p2 @(); Check 'check: no tests' ($rc -eq 0 -and $r -like 'PASS no tests; floor clean*') "[$r] rc=$rc"
W "$p2\.firstmate\crew.md" "# Crew`n- Test command: echo hello ok`n"
$r = Run 'check' $p2 @(); Check 'check: Test command via cmd /c' ($rc -eq 0 -and $r -like 'PASS tests (hello ok);*') "[$r] rc=$rc"
W "$p2\.firstmate\crew.md" "# Crew`nTest command: exit 3`n"
$r = Run 'check' $p2 @(); Check 'check: failing Test command' ($rc -eq 1 -and $r -like 'FAIL tests (exit 3)*') "[$r] rc=$rc"

# --- merge: ff, backlog marked, branch kept, origin untouched
$p = NewProj 0 $false $false
$bare = (Split-Path -Parent $p) + '\origin.git'
$o0 = G $bare rev-parse main
$r = Run 'merge' $p @('-AgentJson', $noAgent)
$sha = G $p rev-parse --short HEAD
Check 'merge ff: landed line' ($rc -eq 0 -and $r -eq "landed s -> main $sha") "[$r] rc=$rc"
Check 'merge ff: crew file on main, branch kept, worktree removed' ((Test-Path "$p\new.txt") -and (G $p rev-parse --verify --quiet refs/heads/fm/s) -and (WtCount $p) -eq 1) (G $p worktree list)
Check 'merge ff: backlog marked' ((Get-Content "$p\.firstmate\backlog.md") -contains '- [done (retired)] s - fm-s/sonnet - note') ([IO.File]::ReadAllText("$p\.firstmate\backlog.md"))
Check 'merge without -Push: origin unchanged' ((G $bare rev-parse main) -eq $o0) ''
Check 'merge: no leftover temp retire copy' (@(Get-ChildItem $env:TEMP -Filter 'qm-retire-*.ps1').Count -eq 0) ''

# --- merge: -DeleteBranch and -Push, with a HANDOFF.md refreshed
$p = NewProj 0 $false $false; $bare = (Split-Path -Parent $p) + '\origin.git'
$r = Run 'merge' $p @('-AgentJson', $noAgent, '-Push', '-DeleteBranch'); $sha = G $p rev-parse --short HEAD
Check 'merge -Push -DeleteBranch: line' ($rc -eq 0 -and $r -eq "landed s -> main $sha pushed branch deleted") "[$r] rc=$rc"
Check 'merge -Push: origin has the commit' ((G $bare rev-parse main) -eq (G $p rev-parse HEAD)) ''
Check 'merge -DeleteBranch: branch gone' (-not (G $p rev-parse --verify --quiet refs/heads/fm/s)) ''
$p = NewProj 0 $false $false
$r = Run 'merge' $p @('-AgentJson', $noAgent, '-DeleteBranch')
Check 'merge -DeleteBranch alone: no push' ($rc -eq 0 -and $r -like '*branch deleted' -and $r -notlike '*pushed*') $r

# --- merge: push failure keeps the merge
$p = NewProj 0 $false $false; $null = G $p remote set-url origin (Join-Path $root 'no-such.git')
$r = Run 'merge' $p @('-AgentJson', $noAgent, '-Push')
Check 'merge push failure: landed line + push FAILED, exit 1, merge stays' ($rc -eq 1 -and $r -like 'landed s -> main *; push FAILED: *' -and (Test-Path "$p\new.txt")) "[$r] rc=$rc"

# --- merge: HANDOFF.md refreshed
$p = NewProj 0 $false $false
W "$p\.firstmate\HANDOFF.md" "# Handoff (updated 2000-01-01)`n`n## Crew`n| a | b |`n|---|---|`n| x | y |`n`n## State of main`nold (x)`n"
$r = Run 'merge' $p @('-AgentJson', $noAgent)
Check 'merge with HANDOFF.md: still one landed line' ($rc -eq 0 -and $r -like 'landed s -> main *' -and @($r -split "`n").Count -eq 1) "[$r] rc=$rc"
Check 'merge refreshed HANDOFF stamp' ([IO.File]::ReadAllText("$p\.firstmate\HANDOFF.md") -notmatch '2000-01-01') ''

# --- merge refusals
$p = NewProj 0 $false $false; W "$p\a.txt" "dirty`n"
$r = Run 'merge' $p @('-AgentJson', $noAgent)
Check 'merge refused: dirty main checkout, nothing retired' ($rc -eq 1 -and $r -like 'refused s: *uncommitted*' -and (WtCount $p) -eq 2 -and ([IO.File]::ReadAllText("$p\.firstmate\backlog.md") -match '\[running\]')) "[$r] rc=$rc"
$p = NewProj 0 $false $false; $null = G $p checkout -q -b other
$r = Run 'merge' $p @('-AgentJson', $noAgent); Check 'merge refused: not on base' ($rc -eq 1 -and $r -like 'refused s: *not on main*') $r
$p = NewProj 0 $false $false; W "$p\.firstmate\reports\s.md" "STATUS: blocked`n"
$r = Run 'merge' $p @('-AgentJson', $noAgent)
Check 'merge refused by qm-retire (report not done): nothing merged' ($rc -eq 1 -and $r -like 'refused s: *not done*' -and -not (Test-Path "$p\new.txt") -and (WtCount $p) -eq 2) "[$r] rc=$rc"
$p = NewProj 0 $true $false
$r = Run 'merge' $p @('-AgentJson', $noAgent)
Check 'merge conflict: refused, nothing retired, backlog and worktree intact, no merge in progress' ($rc -eq 1 -and $r -like 'refused s: merge conflict*' -and (WtCount $p) -eq 2 -and ([IO.File]::ReadAllText("$p\.firstmate\backlog.md") -match '\[running\]') -and -not (G $p rev-parse -q --verify MERGE_HEAD) -and (G $p status --porcelain --untracked-files=no) -eq '') "[$r] rc=$rc"

# --- merge: non-ff (main moved on) makes a merge commit
$p = NewProj 0 $false $false; W "$p\other.txt" "m`n"; $null = G $p add other.txt; $null = G $p commit -m moved
$r = Run 'merge' $p @('-AgentJson', $noAgent)
Check 'merge non-ff: merge commit' ($rc -eq 0 -and $r -like 'landed s -> main *' -and (G $p log -1 --format=%s) -eq 'Merge fm/s') "[$r] $(G $p log -1 --format=%s)"

# --- real tab is closed when the agent is listed (fake herdr only)
$p = NewProj 0 $false $false
$wt = (Split-Path -Parent $p) + '\wt-s'
$aj = Join-Path $root 'agents.json'; W $aj ('{"result":{"agents":[{"name":"fm-s","tab_id":"w1:t5","cwd":"' + $wt.Replace([string][char]92, [string][char]92 + [char]92) + '"}]}}')
Remove-Item -ErrorAction SilentlyContinue $env:FAKE_LOG
$r = Run 'merge' $p @('-AgentJson', $aj)
Check 'merge with agent listed: fake herdr saw tab close' ($rc -eq 0 -and (Log) -match 'CMD tab close w1:t5') "[$r] rc=$rc log=$(Log)"

# --- script safety: no force, no -D
$src = [IO.File]::ReadAllText($script)
Check 'script has no --force push, branch -D or reset --hard' ($src -cnotmatch 'push[^\r\n]*--force|--force-with-lease|branch\s+-D|reset\s+--hard|\bpush\b[^\r\n]*\s-f\b') ''
Check 'script pushes only behind -Push' ((@([regex]::Matches($src, "\bpush\b origin")).Count -eq 1) -and $src -match 'if \(\$Push\) \{[\s\S]*?push origin') ''

Remove-Item -Recurse -Force $root -ErrorAction SilentlyContinue
Write-Host "$($n - $fail)/$n passed"
if ($fail) { exit 1 }
