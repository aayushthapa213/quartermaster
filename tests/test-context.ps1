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
# SessionStart
$p = NewProj 1 0
Check 'session: no HANDOFF -> nothing' (Run $p (@{ cwd = $p; hook_event_name = 'SessionStart' } | ConvertTo-Json -Compress) @('-Session')) ''
Set-Content (Join-Path $p '.firstmate\HANDOFF.md') '# x' -Encoding ASCII
Check 'session: hint' (Run $p (@{ cwd = $p; hook_event_name = 'SessionStart' } | ConvertTo-Json -Compress) @('-Session')) 'Quartermaster: read VISION.md if present, then .firstmate/HANDOFF.md, before anything else. Do not read other .firstmate files yet.'
Remove-Item -Recurse -Force $root
Write-Host "$($n - $fail)/$n passed"
if ($fail) { exit 1 }
