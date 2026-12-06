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
$r = Run @('s', '-Tier', 'sonnet', '-Project', $p); Check 'refused: verdict not go/change' ($r -like 'refused s: review has no VERDICT*' -and $rc -eq 1) "[$r] rc=$rc"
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
Check 'happy: <=3 lines' (@($r -split "`n").Count -le 3) $r
Check 'happy: worktree create flags' ($log -match 'CMD worktree create --cwd .*--branch fm/s --label fm:s --no-focus --trust-repository') $log
Check 'happy: no --workspace on worktree create' ($log -notmatch 'worktree create[^\r\n]*--workspace') $log
Check 'happy: agent start on pane --model sonnet' ($log -match 'CMD agent start fm-s --kind claude --pane wA:p1 -- --permission-mode auto --model sonnet') $log
$exp = Join-Path $p '.firstmate\briefs\s.md'
Check 'happy: prompt is pointer with space-safe abs path' ($log.Contains("  [Read your brief at $exp and follow it.]")) $log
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
Check 'reviewer: prompt points at PromptFile' ($log.Contains("[Read your brief at $pf and follow it.]")) $log
Check 'reviewer: board skipped' ($r -match 'board: n/a') $r
Reset; $r = Run @('ignored', '-Reviewer', '-Tier', 'sonnet', '-PromptFile', $pf, '-Project', $q); Check 'reviewer: -Tier overrides' ((Log) -match '--model sonnet') (Log)
$r = Run @('ignored', '-Reviewer', '-Project', $q); Check 'reviewer: needs PromptFile' ($r -like 'refused assistant:*PromptFile*' -and $rc -eq 1) $r

Remove-Item -Recurse -Force $root -ErrorAction SilentlyContinue
Write-Host "$($n - $fail)/$n passed"
if ($fail) { exit 1 }
