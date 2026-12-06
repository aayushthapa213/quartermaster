# Tests for qm-handoff.ps1. Scratch dir only (the real HANDOFF.md is copied, never written).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-handoff.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$skill = Split-Path -Parent $here
$script = Join-Path $skill 'scripts\qm-handoff.ps1'
$realFm = 'C:\Users\Student\.claude\skills\quartermaster\.firstmate'
$root = Join-Path ([IO.Path]::GetTempPath()) ('qmhand-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $root | Out-Null
$enc = New-Object Text.UTF8Encoding $false
$fail = 0; $n = 0; $em = [string][char]0x2014
function Check($name, $ok, $info) { $script:n++; if ($ok) { Write-Host "ok   $name" } else { $script:fail++; Write-Host "FAIL $name $info" } }
function G { $ErrorActionPreference = 'Continue'; & git -C $args[0] @($args | Select-Object -Skip 1) 2>&1 | Out-Null }
function Run($proj, $action, $text, $agents) {
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script, $action)
    if ($text) { $a += $text }
    $a += @('-Project', $proj)
    if ($agents) { $af = Join-Path $root 'agents.json'; [IO.File]::WriteAllText($af, $agents, $enc); $a += @('-AgentJson', $af) }
    $o = & powershell @a
    $script:code = $LASTEXITCODE
    return (@($o) -join "`n").Trim()
}
# text with the mechanical lines removed: stamp, Crew body, Cron line, State of main heading
function Strip($t) {
    $out = New-Object Text.StringBuilder; $i = 0; $inTbl = $false; $afterSep = $false
    foreach ($l in [regex]::Split($t, '(?<=\n)')) {
        $b = $l.TrimEnd("`r", "`n")
        $i++
        if ($i -eq 1) { continue }
        if ($b -match '^## Crew') { $inTbl = $true } elseif ($b -match '^## ') { $inTbl = $false; $afterSep = $false }
        if ($inTbl -and $afterSep -and $b -match '^\|') { continue }
        if ($inTbl -and $b -match '^\|\s*-{2,}') { $afterSep = $true }
        if ($b -match 'Cron job id:' -or $b -match '^## State of main') { continue }
        [void]$out.Append($l)
    }
    return $out.ToString()
}
function NewProj($tpl) {
    $p = Join-Path $root ([guid]::NewGuid().ToString('N').Substring(0, 6))
    New-Item -ItemType Directory -Force (Join-Path $p '.firstmate') | Out-Null
    G $p init -q -b main; G $p config core.autocrlf false; G $p config user.email t@t; G $p config user.name t
    Set-Content (Join-Path $p 'a.txt') x -Encoding ASCII; G $p add .; G $p commit -q -m one
    $bare = $p + '.git'; & git clone -q --bare $p $bare 2>&1 | Out-Null
    G $p remote add origin $bare; G $p fetch -q origin
    G $p branch -q --set-upstream-to=origin/main main
    Copy-Item $tpl (Join-Path $p '.firstmate\HANDOFF.md')
    return $p
}
function Backlog($p, $lines) { [IO.File]::WriteAllText((Join-Path $p '.firstmate\backlog.md'), ($lines -join "`n") + "`n", $enc) }
function Hf($p) { [IO.File]::ReadAllText((Join-Path $p '.firstmate\HANDOFF.md'), $enc) }
$agentsJson = { param($wt) '{"result":{"agents":[{"name":"fm-foo","agent_status":"working","tab_id":"t1","cwd":"' + $wt + '"},{"name":"other","agent_status":"idle","tab_id":"t9","cwd":"x"},{"name":"fm-bar|x","agent_status":"done","tab_id":"t2","cwd":"C:/nowhere"}]}}' }

$realHash = (Get-FileHash (Join-Path $realFm 'HANDOFF.md')).Hash
$realCopy = Join-Path $root 'real.md'; Copy-Item (Join-Path $realFm 'HANDOFF.md') $realCopy
$tplCopy = Join-Path $root 'tpl.md'; Copy-Item (Join-Path $skill 'templates\HANDOFF.md') $tplCopy
$tplText = [IO.File]::ReadAllText($tplCopy, $enc)
Check 'template is CRLF, real is LF (fixture sanity)' ($tplText.Contains("`r`n") -and -not ([IO.File]::ReadAllText($realCopy, $enc)).Contains("`r`n")) ''

# --- real-shaped file (LF) ---
$p = NewProj $realCopy
$wt = Join-Path $root 'wt-foo'; G $p worktree add -q $wt -b fm/foo
# the backlog is append-only: the id the file already names stays on a watch line
$rid = ([regex]::Match((Hf $p), 'Cron job id:\s*(?:none \()?([0-9a-f]{6,})')).Groups[1].Value
Backlog $p @("- [running] foo $em fm-foo/haiku $em a", "- [running] foo $em fm-foo/sonnet $em b", "- watch: cron $rid (earlier)", '- watch: cron 94947593 deleted (crew empty)', '- watch: cron cafe1234 (running while crew runs)')
$before = Hf $p
$o = Run $p 'refresh' '' (& $agentsJson ($wt.ToUpper().Replace('\', '/')))
$after = Hf $p
$sha = (& git -C $p rev-parse --short HEAD).Trim()
Check 'refresh exit 0 + one line' ($code -eq 0 -and $o -eq "handoff refreshed: crew 2, main $sha") "[$o] $code"
Check 'real LF: non-mechanical lines byte-identical' ((Strip $before) -ceq (Strip $after)) ''
Check 'real LF: no CRLF introduced' (-not $after.Contains("`r")) ''
Check 'stamp replaced' ($after -match '^# HANDOFF - quartermaster skill \(updated \d{4}-\d\d-\d\d \d\d:\d\d\)\n') ''
Check 'crew row: case/slash-insensitive cwd -> branch, newest model' ($after.Contains('| fm-foo | foo | working | t1 | fm/foo | sonnet |')) ''
Check 'crew row: no worktree -> -, pipe escaped, non-fm skipped' ($after.Contains('| fm-bar\|x | bar\|x | done | t2 | - | - |') -and -not $after.Contains('other |')) ''
Check 'cron id from backlog (new id replaces none (...))' ($after -match '(?m)^- Cron job id: cafe1234\b') ''
Check 'state of main: pushed' ($after.Contains("## State of main (pushed, $sha)")) ''
Check '.bak is the previous file' ([IO.File]::ReadAllText((Join-Path $p '.firstmate\HANDOFF.md.bak'), $enc) -ceq $before) ''
Check 'no BOM' ([IO.File]::ReadAllBytes((Join-Path $p '.firstmate\HANDOFF.md'))[0] -eq 35) ''
# idempotent apart from the stamp
$o2 = Run $p 'refresh' '' (& $agentsJson $wt.Replace('\','/'))
Check 'second refresh is stable' ((Strip $after) -ceq (Strip (Hf $p)) -and $after.Substring($after.IndexOf("`n")) -ceq (Hf $p).Substring((Hf $p).IndexOf("`n"))) ''
# ahead of origin
Set-Content (Join-Path $p 'b.txt') y -Encoding ASCII; G $p add .; G $p commit -q -m two
$sha2 = (& git -C $p rev-parse --short HEAD).Trim()
$null = Run $p 'refresh' '' (& $agentsJson $wt.Replace('\','/'))
Check 'state of main: local, N ahead' ((Hf $p).Contains("## State of main (local, 1 ahead, $sha2)")) ''
# cron: id already in file -> untouched; deleted form for a new id
Backlog $p @('- watch: cron cafe1234 (x)')
$h1 = Hf $p; $null = Run $p 'refresh' '' (& $agentsJson $wt.Replace('\','/'))
Check 'cron: id already present -> line untouched' ((Hf $p) -match '(?m)^- Cron job id: cafe1234\b') ''
Backlog $p @('- watch: cron cafe1234 (x)', '- watch: cron deadbeef deleted (crew empty)'); $null = Run $p 'refresh' '' (& $agentsJson $wt.Replace('\','/'))
Check 'cron: deleted -> none (<id> deleted)' ((Hf $p) -match '(?m)^- Cron job id: none \(deadbeef deleted\)') ''
# herdr unavailable -> table untouched
$c1 = Hf $p; $o = Run $p 'refresh' '' 'not json'
Check 'herdr unavailable: crew table left alone' ($code -eq 0 -and $o -like 'handoff refreshed: crew ?, main*' -and (Hf $p).Contains('| fm-foo | foo |')) "[$o]"
# none row
$null = Run $p 'refresh' '' '{"result":{"agents":[]}}'
Check 'no agents -> (none) row' ((Hf $p).Contains("| (none) | - | all retired | - | - | - |`n") -and -not (Hf $p).Contains('| fm-foo')) ''

# --- template (CRLF), no State/backlog ---
$p = NewProj $tplCopy; $before = Hf $p
$o = Run $p 'refresh' '' (& $agentsJson $p.Replace('\','/'))
$after = Hf $p
Check 'template CRLF: non-mechanical lines byte-identical' ((Strip $before) -ceq (Strip $after)) ''
Check 'template CRLF: every LF still preceded by CR' (([regex]::Matches($after, "(?<!\r)\n")).Count -eq 0) ''
Check 'template: placeholder row replaced, cron placeholder kept (no backlog)' (-not $after.Contains('fm-<slug>') -and $after.Contains('Cron job id: <id or none>.')) ''
Check 'template: State of main heading rewritten with the real sha' ($after -match '(?m)^## State of main \((local|pushed)[^)<]*, [0-9a-f]{7,}[^)<]*\)\r$' -and -not $after.Contains('<sha>')) ''

# --- decision ---
$p = NewProj $realCopy
$o = Run $p 'decision' 'use X because Y' ''
$t = Hf $p; $ls = $t -split "`n"; $ix = [array]::IndexOf($ls, '## Decisions (newest first)')
Check 'decision: first line under heading, dated' ($code -eq 0 -and $ls[$ix + 1] -ceq ('- ' + (Get-Date -Format 'yyyy-MM-dd') + ': use X because Y')) "[$($ls[$ix+1])]"
Check 'decision: rest untouched' ((($realCopy | ForEach-Object { [IO.File]::ReadAllText($_, $enc) }) -ceq ($t.Replace($ls[$ix + 1] + "`n", '')))) ''
$p = NewProj $tplCopy; $null = Run $p 'decision' 'crlf one' ''
Check 'decision keeps CRLF' ((Hf $p) -match "(?m)^- \d{4}-\d\d-\d\d: crlf one\r\n" -and ([regex]::Matches((Hf $p), "(?<!\r)\n")).Count -eq 0) ''
# 120-line refusal
$p = NewProj $realCopy
$pad = (Hf $p).TrimEnd("`n") + "`n" + ((1..(120 - ((Hf $p) -split "`n").Count + 1) | ForEach-Object { "pad $_" }) -join "`n") + "`n"
[IO.File]::WriteAllText((Join-Path $p '.firstmate\HANDOFF.md'), $pad, $enc)
$cnt = (Hf $p).TrimEnd("`n").Split("`n").Count
$o = Run $p 'decision' 'one more' ''
Check "decision at $cnt lines: refused, exit 1, file unchanged" ($code -eq 1 -and $o -like 'refused:*prune*' -and (Hf $p) -ceq $pad) "[$o] $code $cnt"
$o = Run $p 'refresh' '' '{"result":{"agents":[{"name":"fm-a","agent_status":"idle","tab_id":"1","cwd":"c"},{"name":"fm-c","agent_status":"idle","tab_id":"3","cwd":"c"},{"name":"fm-d","agent_status":"idle","tab_id":"4","cwd":"c"},{"name":"fm-e","agent_status":"idle","tab_id":"5","cwd":"c"},{"name":"fm-b","agent_status":"idle","tab_id":"2","cwd":"c"}]}}'
Check 'refresh over 120 lines: not refused, WARN' ($code -eq 0 -and $o -like '*WARN*') "[$o]"

# --- watch rule: only the Cron line is compared (herdr unavailable, so the crew table is left alone) ---
function CronLine($t) { ([regex]::Match($t, '(?m)^- Cron job id:.*$')).Value }
function SetCron($proj, $v) { [IO.File]::WriteAllText((Join-Path $proj '.firstmate\HANDOFF.md'), [regex]::Replace((Hf $proj), '(?m)^- Cron job id:.*$', ('- Cron job id: ' + $v)), $enc) }
$p = NewProj $realCopy; SetCron $p 'cafe1234.'
Backlog $p @('- watch: cron cafe1234 (running while crew runs)'); $null = Run $p 'refresh' '' 'not json'
Check 'watch: same id still running -> Cron line unchanged' ((CronLine (Hf $p)) -ceq '- Cron job id: cafe1234.') (CronLine (Hf $p))
Backlog $p @('- watch: cron cafe1234 (running while crew runs)', '- watch: cron cafe1234 deleted (crew empty)'); $null = Run $p 'refresh' '' 'not json'
Check 'watch: same id running -> deleted: none (<id> deleted)' ((CronLine (Hf $p)) -ceq '- Cron job id: none (cafe1234 deleted).') (CronLine (Hf $p))
$p = NewProj $realCopy; SetCron $p 'none (7246569b deleted, crew empty).'; $cl = CronLine (Hf $p)
Backlog $p @('- watch: cron 7246569b deleted (crew empty)'); $null = Run $p 'refresh' '' 'not json'
Check 'watch: same id both deleted -> Cron line bytes unchanged' ((CronLine (Hf $p)) -ceq $cl) (CronLine (Hf $p))
$p = NewProj $realCopy; SetCron $p 'none (7246569b deleted, crew empty).'; $cl = CronLine (Hf $p)
Backlog $p @('- watch: cron cafe1234 (running while crew runs)'); $null = Run $p 'refresh' '' 'not json'
Check 'watch: file id on no backlog watch line, newest id differs -> Cron line unchanged' ((CronLine (Hf $p)) -ceq $cl) (CronLine (Hf $p))

Check 'real HANDOFF.md untouched' ((Get-FileHash (Join-Path $realFm 'HANDOFF.md')).Hash -eq $realHash) ''
Remove-Item -Recurse -Force $root -ErrorAction SilentlyContinue
Write-Host "$($n - $fail)/$n passed"
if ($fail) { exit 1 }
