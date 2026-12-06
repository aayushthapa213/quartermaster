# Tests for qm-dispatch.ps1 against a native fake herdr (.cmd shim). Scratch dirs only; no real agents.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-dispatch.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$script = Join-Path (Split-Path -Parent $here) 'scripts\qm-dispatch.ps1'
$root = Join-Path ([IO.Path]::GetTempPath()) ('qmdisp-' + [guid]::NewGuid().ToString('N'))
$utf8 = New-Object Text.UTF8Encoding($false)
New-Item -ItemType Directory -Force $root | Out-Null
$fail = 0; $n = 0
function W($p, $t) { New-Item -ItemType Directory -Force (Split-Path -Parent $p) | Out-Null; [IO.File]::WriteAllText($p, $t, $utf8) }
function Check($name, $ok, $info) { $script:n++; if ($ok) { Write-Host "ok   $name" } else { $script:fail++; Write-Host "FAIL $name : $info" } }

# fake herdr: logs argv (one per line) to $env:FAKE_LOG, canned JSON read from files in %~dp0
$fake = Join-Path $root 'fake'
W "$fake\herdr.cmd" "@powershell -NoProfile -ExecutionPolicy Bypass -File `"%~dp0fake.ps1`" %*`r`n"
W "$fake\fake.ps1" @'
$d = Split-Path -Parent $MyInvocation.MyCommand.Path
Add-Content -LiteralPath $env:FAKE_LOG -Encoding UTF8 -Value ('CMD ' + ($args -join ' '))
foreach ($a in $args) { Add-Content -LiteralPath $env:FAKE_LOG -Encoding UTF8 -Value ('  [' + $a + ']') }
$k = "$($args[0]) $($args[1])"
$f = switch ($k) { 'agent list' { 'agents.json' } 'agent get' { 'get.json' } 'worktree create' { 'wt.json' } 'tab create' { 'tab.json' } default { $null } }
if ($f -and (Test-Path "$d\$f")) { Get-Content -Raw "$d\$f" }
'@
W "$fake\agents.json" '{"id":"x","result":{"agents":[{"name":"fm-other","tab_id":"w1:t9"}]}}'
W "$fake\get.json" '{"id":"x","result":{"agent":{"name":"fm-x","agent_status":"working","interactive_ready":true}}}'
W "$fake\wt.json" '{"id":"x","result":{"root_pane":{"pane_id":"wA:p1"},"tab":{"tab_id":"wA:t1"},"worktree":{"path":"C:\\wt\\fm-s"}}}'
W "$fake\tab.json" '{"id":"x","result":{"root_pane":{"pane_id":"wB:p2"},"tab":{"tab_id":"wB:t2"}}}'
$env:FAKE_LOG = Join-Path $root 'argv.log'
$env:HERDR_WORKSPACE_ID = 'wTest'

function Run($extra) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script, '-HerdrExe', (Join-Path $fake 'herdr.cmd')) + $extra
    $o = & powershell @a
    $script:rc = $LASTEXITCODE
    return (@($o) -join "`n").Trim()
}
function NewProj($slug, $advice, $verdict, $git) {
    $p = Join-Path $root ('proj ' + [guid]::NewGuid().ToString('N').Substring(0, 5))
    New-Item -ItemType Directory -Force $p | Out-Null
    if ($git) { New-Item -ItemType Directory -Force "$p\.git" | Out-Null }
    if ($slug) {
        W "$p\.firstmate\briefs\$slug.md" "# Brief`nline with `"quotes`", a backtick `` and `$HOME`n## Assistant's advice`n$advice`n## Rules`nx`n"
        if ($verdict) { W "$p\.firstmate\reviews\$slug.md" "reviewer notes`nVERDICT: $verdict`n" }
    }
    return $p
}
function Log() { if (Test-Path $env:FAKE_LOG) { [IO.File]::ReadAllText($env:FAKE_LOG) } else { '' } }
function Reset() { Remove-Item -ErrorAction SilentlyContinue $env:FAKE_LOG; Set-Content "$fake\agents.json" '{"id":"x","result":{"agents":[{"name":"fm-other"}]}}' }

# --- gate refusals
Reset; $p = NewProj $null '' $null $true
$r = Run @('s', '-Tier', 'sonnet', '-Project', $p); Check 'refused: no brief' ($r -like 'refused s: no brief*' -and $rc -eq 1) "[$r] rc=$rc"
$p = NewProj 's' 'real advice' $null $true
$r = Run @('s', '-Tier', 'sonnet', '-Project', $p); Check 'refused: no review' ($r -like 'refused s: no review*' -and $rc -eq 1) "[$r] rc=$rc"
$p = NewProj 's' 'real advice' 'stop' $true
$r = Run @('s', '-Tier', 'sonnet', '-Project', $p); Check 'refused: verdict stop' ($r -eq 'refused s: review says stop' -and $rc -eq 1) "[$r] rc=$rc"
$p = NewProj 's' 'real advice' 'stop' $true; [IO.File]::AppendAllText("$p\.firstmate\reviews\s.md", "body: VERDICT: go`nVERDICT: go`n", $utf8)
$r = Run @('s', '-Tier', 'sonnet', '-Project', $p); Check 'refused: later VERDICT: go does not override first stop' ($r -eq 'refused s: review says stop' -and $rc -eq 1) "[$r] rc=$rc"
foreach ($v in 'go | change | stop', 'go/change', 'maybe', '**go**') {
    $p = NewProj 's' 'real advice' $v $true; $r = Run @('s', '-Tier', 'sonnet', '-Project', $p)
    Check "refused: verdict [$v]" ($r -eq 'refused s: review has no single VERDICT' -and $rc -eq 1) "[$r] rc=$rc"
}
$p = NewProj 's' 'real advice' $null $true; W "$p\.firstmate\reviews\s.md" "no verdict here`n"; $r = Run @('s', '-Tier', 'sonnet', '-Project', $p)
Check 'refused: no VERDICT line' ($r -eq 'refused s: review has no single VERDICT') $r
foreach ($v in 'change', 'CHANGE', 'change (parts 1-3; part 3 is close to go)', 'go') {
    $p = NewProj 's' 'real advice' $v $true; $r = Run @('s', '-Tier', 'sonnet', '-Project', $p, '-DryRun')
    Check "gate passes: verdict [$v]" ($rc -eq 0 -and $r -match '(?m)^1\. ') "[$r] rc=$rc"
}
$p = NewProj 's' '(filled after review)' 'go' $true
$r = Run @('s', '-Tier', 'sonnet', '-Project', $p); Check 'refused: placeholder advice' ($r -like "refused s: *advice*" -and $rc -eq 1) "[$r] rc=$rc"
$p = NewProj 's' '' 'change' $true
$r = Run @('s', '-Tier', 'sonnet', '-Project', $p); Check 'refused: empty advice' ($r -like "refused s: *advice*" -and $rc -eq 1) "[$r] rc=$rc"
Check 'refusals touched nothing' ((Log) -eq '') (Log)
$p = NewProj 's' 'go on' 'go' $true
$r = Run @('s', '-Tier', 'gold', '-Project', $p); Check 'bad tier rejected' ($rc -ne 0) "rc=$rc"

# --- existing agent
Reset; Set-Content "$fake\agents.json" '{"id":"x","result":{"agents":[{"name":"fm-s","tab_id":"w1:t1"}]}}'
$r = Run @('s', '-Tier', 'sonnet', '-Project', $p); Check 'refused: agent exists' ($r -eq 'refused s: agent fm-s already exists' -and $rc -eq 1) "[$r] rc=$rc"
Check 'exists: no worktree created' ((Log) -notmatch 'worktree create') (Log)

# --- happy path (worktree mode), project path with a space
Reset
$r = Run @('s', '-Tier', 'sonnet', '-Project', $p); $log = Log
Check 'happy: exit 0, dispatched line' ($rc -eq 0 -and $r -like 'dispatched fm-s (sonnet) tab wA:t1 pane wA:p1*') "[$r] rc=$rc"
Check 'happy: <=4 lines' (@($r -split "`n").Count -le 4) $r
Check 'happy: worktree create flags' ($log -match 'CMD worktree create --cwd .*--branch fm/s --label fm:s --no-focus --trust-repository') $log
Check 'happy: no --workspace on worktree create' ($log -notmatch 'worktree create[^\r\n]*--workspace') $log
Check 'happy: agent start on pane --model sonnet' ($log -match 'CMD agent start fm-s --kind claude --pane wA:p1 -- --permission-mode auto --model sonnet') $log
$exp = Join-Path $p '.firstmate\briefs\s.md'
Check 'happy: prompt is pointer with space-safe abs path' ($log.Contains("  [Read your brief at $exp and follow it. The project's shared state is $p\.firstmate\ (absolute path; do not use a relative .firstmate).]")) $log
Check 'happy: worktree path/branch line' ($r -like '*worktree C:\wt\fm-s branch fm/s*') $r
Check 'happy: board line present' ($r -match 'board: ') $r

# --- plain mode uses tab create with workspace
Reset; $r = Run @('s', '-Tier', 'haiku', '-Plain', '-Project', $p); $log = Log
Check 'plain: tab create with workspace, no worktree' ($log -match 'CMD tab create --workspace wTest --cwd .* --label fm:s --no-focus' -and $log -notmatch 'worktree create' -and $r -like 'dispatched fm-s (haiku) tab wB:t2 pane wB:p2*') "[$r] $log"
$old = $env:HERDR_WORKSPACE_ID; $env:HERDR_WORKSPACE_ID = ''
Reset; $r = Run @('s', '-Tier', 'haiku', '-Plain', '-Project', $p); Check 'plain: refused without HERDR_WORKSPACE_ID' ($r -like 'refused s: plain mode needs HERDR_WORKSPACE_ID*' -and $rc -eq 1) $r
$env:HERDR_WORKSPACE_ID = $old

# --- dry run
Reset; $r = Run @('s', '-Tier', 'sonnet', '-DryRun', '-Project', $p)
Check 'dry-run: numbered commands, runs nothing' ($rc -eq 0 -and $r -match '(?m)^1\. ' -and $r -match 'agent start fm-s' -and (Log) -eq '') "[$r] log=[$(Log)]"

# --- reviewer mode: no gate, plain, fm-assistant, opus default, pointer to PromptFile
$q = NewProj $null '' $null $true
$pf = Join-Path $root 'rev prompt.md'; W $pf "review this`n"
Reset; $r = Run @('ignored', '-Reviewer', '-PromptFile', $pf, '-Project', $q); $log = Log
Check 'reviewer: skips gate, fm-assistant, opus, plain tab' ($rc -eq 0 -and $log -match 'CMD tab create .*--label fm:assistant' -and $log -match 'agent start fm-assistant .*--model opus' -and $log -notmatch 'worktree create' -and $r -like 'dispatched fm-assistant (opus)*') "[$r] $log"
Check 'reviewer: prompt points at PromptFile' ($log.Contains("[Read your brief at $pf and follow it. The project's shared state is $q\.firstmate\ ")) $log
Check 'reviewer: board skipped' ($r -match 'board: n/a') $r
Reset; $r = Run @('ignored', '-Reviewer', '-Tier', 'sonnet', '-PromptFile', $pf, '-Project', $q); Check 'reviewer: -Tier overrides' ((Log) -match '--model sonnet') (Log)
$r = Run @('ignored', '-Reviewer', '-Project', $q); Check 'reviewer: needs PromptFile' ($r -like 'refused assistant:*PromptFile*' -and $rc -eq 1) $r

# --- time limits (limits.json)
function Lim($pp) { $f = "$pp\.firstmate\limits.json"; if (Test-Path $f) { [IO.File]::ReadAllText($f) | ConvertFrom-Json } else { $null } }
function AddBrief($pp, $slug, $text) { [IO.File]::AppendAllText("$pp\.firstmate\briefs\$slug.md", $text, $utf8) }
$lp = NewProj 's' 'go on' 'go' $true
Reset; $r = Run @('s', '-Tier', 'sonnet', '-Project', $lp); $L = Lim $lp
Check 'limit: tier default written' ($L.'fm-s'.limit_min -eq 45 -and $L.'fm-s'.started_utc) ([IO.File]::ReadAllText("$lp\.firstmate\limits.json"))
Check 'limit: no BOM' ([IO.File]::ReadAllBytes("$lp\.firstmate\limits.json")[0] -eq 123) 'BOM'
Check 'limit: output line, <=4 lines' ($r -match '(?m)^limit: 45 min; wait: herdr agent wait fm-s --until done --timeout 2700000$' -and @($r -split "`n").Count -le 4) $r
$lp = NewProj 's' 'go on' 'go' $true; Reset; $null = Run @('s', '-Tier', 'opus', '-Project', $lp); Check 'limit: opus 60, timeout 3600000' ((Lim $lp).'fm-s'.limit_min -eq 60) ''
$lp = NewProj 's' 'go on' 'go' $true; Reset; $null = Run @('s', '-Tier', 'haiku', '-Project', $lp); Check 'limit: haiku 20' ((Lim $lp).'fm-s'.limit_min -eq 20) ''
$lp = NewProj 's' 'go on' 'go' $true; AddBrief $lp 's' "Time limit: 10 min`n"
Reset; $r = Run @('s', '-Tier', 'sonnet', '-Project', $lp); Check 'limit: brief line wins over tier default' ((Lim $lp).'fm-s'.limit_min -eq 10 -and $r -match 'limit: 10 min') $r
Reset; Remove-Item "$lp\.firstmate\limits.json"; $r = Run @('s', '-Tier', 'sonnet', '-Minutes', '7', '-Project', $lp); Check 'limit: -Minutes wins over brief' ((Lim $lp).'fm-s'.limit_min -eq 7 -and $r -match 'timeout 420000') $r
$lp = NewProj 's' 'go on' 'go' $true; AddBrief $lp 's' "Quote: `Time limit: 10 min` and a sentence saying Time limit: 5 min is a format.`n"
Reset; $null = Run @('s', '-Tier', 'sonnet', '-Project', $lp); Check 'limit: phrase inside a sentence/backticks ignored' ((Lim $lp).'fm-s'.limit_min -eq 45) ''
$lp = NewProj 's' 'go on' 'go' $true; AddBrief $lp 's' "- time limit: 12 MIN`n"
Reset; $null = Run @('s', '-Tier', 'sonnet', '-Project', $lp); Check 'limit: bullet, any case' ((Lim $lp).'fm-s'.limit_min -eq 12) ''
$lp = NewProj 's' 'go on' 'go' $true; Reset; $null = Run @('s', '-Tier', 'sonnet', '-DryRun', '-Project', $lp)
Check 'limit: dry-run writes nothing' (-not (Test-Path "$lp\.firstmate\limits.json")) ''
$lp = NewProj 's' 'go on' 'go' $true; W "$lp\.firstmate\limits.json" '{garbage'; Reset; $null = Run @('s', '-Tier', 'sonnet', '-Project', $lp)
Check 'limit: corrupt file recreated' ((Lim $lp).'fm-s'.limit_min -eq 45) ''
$lp = NewProj 's' 'go on' 'go' $true; Reset; Set-Content "$fake\agents.json" '{"id":"x","result":{"agents":[{"name":"fm-s"}]}}'; $null = Run @('s', '-Tier', 'sonnet', '-Project', $lp)
Check 'limit: refusal writes nothing' (-not (Test-Path "$lp\.firstmate\limits.json")) ''
# merge + -Extend
$lp = NewProj 's' 'go on' 'go' $true; $old = ([DateTime]::UtcNow.AddMinutes(-30)).ToString('o')
W "$lp\.firstmate\limits.json" ('{"fm-a":{"limit_min":20,"started_utc":"' + $old + '"},"fm-s":{"limit_min":45,"started_utc":"' + $old + '","checkpoint_utc":"' + $old + '"}}')
Reset; $r = Run @('s', '-Extend', '15', '-Project', $lp); $L = Lim $lp
Check 'extend: limit = elapsed + n, only that entry, no herdr call, checkpoint cleared' ($rc -eq 0 -and $L.'fm-s'.limit_min -in 45, 46 -and $L.'fm-s'.started_utc -eq $old -and -not $L.'fm-s'.checkpoint_utc -and $L.'fm-a'.limit_min -eq 20 -and (Log) -eq '') "[$r] $(Lim $lp | ConvertTo-Json) log=[$(Log)]"
$r = Run @('zzz', '-Extend', '5', '-Project', $lp); Check 'extend: refused without entry' ($r -like 'refused zzz: no limit entry*' -and $rc -eq 1) "[$r] rc=$rc"
$r = Run @('s', '-Extend', '0', '-Project', $lp); Check 'extend: refuses 0' ($rc -eq 1) "[$r]"
Reset; $null = Run @('s', '-Tier', 'sonnet', '-Project', $lp); $L = Lim $lp; Check 'merge: dispatch keeps other entries' ($L.'fm-a' -and $L.'fm-s' -and $L.'fm-s'.limit_min -eq 45) ''
Reset; $r = Run @('ignored', '-Reviewer', '-PromptFile', $pf, '-Project', $q); Check 'limit: reviewer 20' ((Lim $q).'fm-assistant'.limit_min -eq 20 -and $r -match 'limit: 20 min') $r


# --- handoff refresh line (last line, only when HANDOFF.md exists; dry-run and refusals never refresh)
$env:PATH = "$fake;$env:PATH"   # qm-handoff calls bare herdr
$hp = NewProj 's' 'go on' 'go' $true
W "$hp\.firstmate\HANDOFF.md" "# Handoff (updated 2000-01-01)`n`n## Crew`n| a | b |`n|---|---|`n| x | y |`n`n## State of main`nold (x)`n"
Reset; $r = Run @('s', '-Tier', 'sonnet', '-Project', $hp); $ls = @($r -split "`n")
Check 'handoff: refresh line appended last, first four lines unchanged' ($rc -eq 0 -and $ls.Count -eq 5 -and $ls[0] -like 'dispatched fm-s (sonnet)*' -and $ls[3] -like 'limit: 45 min*' -and $ls[4] -match '^handoff') $r
Check 'handoff: HANDOFF.md stamp rewritten' ([IO.File]::ReadAllText("$hp\.firstmate\HANDOFF.md") -notmatch '2000-01-01') ''
$hp = NewProj 's' 'go on' 'go' $true; W "$hp\.firstmate\HANDOFF.md" "# Handoff (updated 2000-01-01)`n"
Reset; $r = Run @('s', '-Tier', 'sonnet', '-Project', $hp); $ls = @($r -split "`n")
Check 'handoff: unrefreshable file gives `handoff: not refreshed`, still dispatched' ($rc -eq 0 -and $ls[-1] -like 'handoff*' -and $ls[0] -like 'dispatched*') $r
$hp = NewProj 's' 'go on' 'go' $true; W "$hp\.firstmate\HANDOFF.md" "# Handoff (updated 2000-01-01)`n"
Reset; $r = Run @('s', '-Tier', 'sonnet', '-DryRun', '-Project', $hp); Check 'handoff: dry-run does not refresh' ($r -notmatch 'handoff' -and [IO.File]::ReadAllText("$hp\.firstmate\HANDOFF.md") -match '2000-01-01') $r
$hp = NewProj 's' 'go on' 'stop' $true; W "$hp\.firstmate\HANDOFF.md" "# Handoff (updated 2000-01-01)`n"
$r = Run @('s', '-Tier', 'sonnet', '-Project', $hp); Check 'handoff: refusal does not refresh' ($rc -eq 1 -and $r -notmatch 'handoff' -and [IO.File]::ReadAllText("$hp\.firstmate\HANDOFF.md") -match '2000-01-01') $r
$hp = NewProj $null '' $null $true; W "$hp\.firstmate\HANDOFF.md" "# Handoff (updated 2000-01-01)`n"
Reset; $r = Run @('ignored', '-Reviewer', '-PromptFile', $pf, '-Project', $hp); Check 'handoff: reviewer mode refreshes too' ($rc -eq 0 -and @($r -split "`n")[-1] -like 'handoff*') $r
Remove-Item -Recurse -Force $root -ErrorAction SilentlyContinue
Write-Host "$($n - $fail)/$n passed"
if ($fail) { exit 1 }
