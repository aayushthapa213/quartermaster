# Tests for qm-context.ps1. Scratch dir only. Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-context.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$script = Join-Path (Split-Path -Parent $here) 'scripts\qm-context.ps1'
$root = Join-Path ([IO.Path]::GetTempPath()) ('qmctx-' + [guid]::NewGuid().ToString('N'))
$fail = 0; $n = 0
function Run($proj, $json, $extra) {
    $a = @('-NoProfile','-ExecutionPolicy','Bypass','-File',$script) + $extra
    $o = $json | & powershell @a
    $script:lastExit = $LASTEXITCODE
    return (@($o) -join "`n").Trim()
}
function Check($name, $got, $want, $exit) {
    $script:n++
    $ok = ($got -eq $want) -or ($want -like '~*' -and $got -like $want.Substring(1))
    if ($lastExit -ne 0) { $ok = $false }
    if (-not $ok) { $script:fail++; Write-Host "FAIL $name : got [$got] want [$want] exit $lastExit" } else { Write-Host "ok   $name" }
}
function NewProj($tokens, $window) {
    $p = Join-Path $root ([guid]::NewGuid().ToString('N').Substring(0,6))
    New-Item -ItemType Directory -Force (Join-Path $p '.firstmate') | Out-Null
    if ($window) { Set-Content (Join-Path $p '.firstmate\crew.md') "Context window: $window" -Encoding ASCII }
    $t = Join-Path $p 't.jsonl'
    $main = '{"type":"assistant","isSidechain":false,"message":{"usage":{"input_tokens":10,"cache_creation_input_tokens":' + [int]($tokens/2) + ',"cache_read_input_tokens":' + ($tokens - 10 - [int]($tokens/2)) + ',"output_tokens":5}}}'
    $side = '{"type":"assistant","isSidechain":true,"message":{"usage":{"input_tokens":900000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}}'
    Set-Content $t @('not json', $main, $side, '{"type":"user","message":{"content":"x"}}') -Encoding ASCII
    return $p
}
function Inp($p, $ev) { (@{ transcript_path = (Join-Path $p 't.jsonl'); cwd = $p; hook_event_name = $ev } | ConvertTo-Json -Compress) }

# window 1,000,000 via crew.md: 20% / 32% / 40%
$p = NewProj 200000 1000000; Check '20% silent' (Run $p (Inp $p 'UserPromptSubmit') @()) '' 
$p = NewProj 320000 1000000; $r = Run $p (Inp $p 'PostToolBatch') @(); Check '32% line' $r '{"hookSpecificOutput":{"hookEventName":"PostToolBatch","additionalContext":"Context 32%: refresh .firstmate/HANDOFF.md now"}}'
$r2 = Run $p (Inp $p 'PostToolBatch') @(); Check '32% once only' $r2 ''
$p = NewProj 400000 1000000; $r = Run $p (Inp $p 'UserPromptSubmit') @(); Check '40% line' $r '~*Context 35%+: HANDOFF.md must be current; compact now (or the auto-compact will)*'
# crossing 30 -> 35 warns again; drop resets
$p = NewProj 310000 1000000; $null = Run $p (Inp $p 'UserPromptSubmit') @()
$p2 = $p; Copy-Item (Join-Path (NewProj 360000 1000000) 't.jsonl') (Join-Path $p2 't.jsonl') -Force
Check '30->36 warns again' (Run $p2 (Inp $p2 'UserPromptSubmit') @()) '~*Context 35%+*'
# window parameter and default
$p = NewProj 320000 0; Check 'param window 200000 -> 100%+' (Run $p (Inp $p 'UserPromptSubmit') @('-Window','200000')) '~*Context 35%+*'
$p = NewProj 320000 0; Check 'default 1M -> 32%' (Run $p (Inp $p 'UserPromptSubmit') @()) '~*Context 32%*'
# never block cases
$p = NewProj 400000 1000000
Check 'bad json' (Run $p 'not json {' @()) ''
Check 'empty stdin' (Run $p '' @()) ''
Check 'missing transcript' (Run $p (@{ transcript_path = 'C:\nope\x.jsonl'; cwd = $p } | ConvertTo-Json -Compress) @()) ''
Set-Content (Join-Path $p 't.jsonl') '{"type":"user","message":{"content":"x"}}' -Encoding ASCII
Check 'no usage yet' (Run $p (Inp $p 'UserPromptSubmit') @()) ''
$fs = [IO.File]::Open((Join-Path $p 't.jsonl'), 'Open', 'Read', 'None')
Check 'locked transcript' (Run $p (Inp $p 'UserPromptSubmit') @()) ''
$fs.Close()
$q = Join-Path $root 'nofm'; New-Item -ItemType Directory $q | Out-Null
Check 'no .firstmate dir' (Run $q (@{ transcript_path = (Join-Path $p 't.jsonl'); cwd = $q } | ConvertTo-Json -Compress) @()) ''
# 30% crossing starts qm-handoff refresh detached (fake via -HandoffScript); output contract unchanged
function Fake($body) { $f = Join-Path $root ([guid]::NewGuid().ToString('N').Substring(0,6) + '.ps1'); Set-Content $f $body -Encoding ASCII; return $f }
function WaitFor($f, $sec) { for ($k = 0; $k -lt ($sec * 4); $k++) { if (Test-Path -LiteralPath $f) { return $true }; Start-Sleep -Milliseconds 250 }; return $false }
$want30 = '{"hookSpecificOutput":{"hookEventName":"PostToolBatch","additionalContext":"Context 32%: refresh .firstmate/HANDOFF.md now. Mechanical sections refreshing; update Decisions / Next steps by hand."}}'
$p = NewProj 320000 1000000; Set-Content (Join-Path $p '.firstmate\HANDOFF.md') '# x' -Encoding ASCII
$mk = Join-Path $root 'ran1.txt'
$fk = Fake ('param($Action,$Project) Write-Output "noise on stdout"; Set-Content -LiteralPath "' + $mk + '" -Value "$Action|$Project" -Encoding ASCII')
Check '30%: hint says mechanical sections refreshing; child noise not in hook stdout' (Run $p (Inp $p 'PostToolBatch') @('-HandoffScript', $fk)) $want30
$ok = WaitFor $mk 15
$got = ''; if ($ok) { $got = (Get-Content -LiteralPath $mk -TotalCount 1) }
Check '30%: qm-handoff refresh -Project <dir> was started' $got "refresh|$p"
Remove-Item -LiteralPath $mk -ErrorAction SilentlyContinue
$null = Run $p (Inp $p 'PostToolBatch') @('-HandoffScript', $fk)
Start-Sleep -Seconds 2
Check '30% again (no new crossing): no second refresh' (Test-Path -LiteralPath $mk) $false
# failing child: hook still prints and exits 0
$p = NewProj 320000 1000000; Set-Content (Join-Path $p '.firstmate\HANDOFF.md') '# x' -Encoding ASCII
$bad = Fake 'Write-Output "boom"; throw "refresh failed"'
Check 'refresh fails: hook still prints one line, exit 0' (Run $p (Inp $p 'PostToolBatch') @('-HandoffScript', $bad)) $want30
$p = NewProj 320000 1000000; Set-Content (Join-Path $p '.firstmate\HANDOFF.md') '# x' -Encoding ASCII
Check 'refresh script missing: hook still prints, exit 0' (Run $p (Inp $p 'PostToolBatch') @('-HandoffScript', (Join-Path $root 'nope.ps1'))) $want30
# slow child must not delay the hook (timeout is 5 s)
$p = NewProj 320000 1000000; Set-Content (Join-Path $p '.firstmate\HANDOFF.md') '# x' -Encoding ASCII
$slow = Fake 'Start-Sleep -Seconds 20'
$sw = [Diagnostics.Stopwatch]::StartNew(); $r = Run $p (Inp $p 'PostToolBatch') @('-HandoffScript', $slow); $sw.Stop()
Check "slow refresh child: hook returns fast ($([int]$sw.Elapsed.TotalSeconds)s < 4s) with the line" ($r -eq $want30 -and $sw.Elapsed.TotalSeconds -lt 4) $true
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like "*$($slow.Replace('\','\\'))*" -or $_.CommandLine -like "*$slow*" } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
# no HANDOFF.md -> no refresh, old line; 35% -> no refresh
$p = NewProj 320000 1000000; $mk2 = Join-Path $root 'ran2.txt'
$fk2 = Fake ('Set-Content -LiteralPath "' + $mk2 + '" -Value x -Encoding ASCII')
Check 'no HANDOFF.md: plain 30% line, no refresh' (Run $p (Inp $p 'PostToolBatch') @('-HandoffScript', $fk2)) '{"hookSpecificOutput":{"hookEventName":"PostToolBatch","additionalContext":"Context 32%: refresh .firstmate/HANDOFF.md now"}}'
$p = NewProj 400000 1000000; Set-Content (Join-Path $p '.firstmate\HANDOFF.md') '# x' -Encoding ASCII
$null = Run $p (Inp $p 'PostToolBatch') @('-HandoffScript', $fk2); Start-Sleep -Seconds 2
Check '35%: no refresh started' (Test-Path -LiteralPath $mk2) $false
# SessionStart
$p = NewProj 1 0
Check 'session: no HANDOFF -> nothing' (Run $p (@{ cwd = $p; hook_event_name = 'SessionStart' } | ConvertTo-Json -Compress) @('-Session')) ''
Set-Content (Join-Path $p '.firstmate\HANDOFF.md') '# x' -Encoding ASCII
Check 'session: hint' (Run $p (@{ cwd = $p; hook_event_name = 'SessionStart' } | ConvertTo-Json -Compress) @('-Session')) 'Quartermaster: read VISION.md if present, then .firstmate/HANDOFF.md, before anything else. Do not read other .firstmate files yet.'
Remove-Item -Recurse -Force $root
Write-Host "$($n - $fail)/$n passed"
if ($fail) { exit 1 }
