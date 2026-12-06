# Tests for qm-watch.ps1 time limits via the -AgentJson seam. Scratch dirs only.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-watch.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$script = Join-Path (Split-Path -Parent $here) 'scripts\qm-watch.ps1'
$root = Join-Path ([IO.Path]::GetTempPath()) ('qmwatch-' + [guid]::NewGuid().ToString('N'))
$utf8 = New-Object Text.UTF8Encoding($false)
$fail = 0; $n = 0
function W($p, $t) { New-Item -ItemType Directory -Force (Split-Path -Parent $p) | Out-Null; [IO.File]::WriteAllText($p, $t, $utf8) }
function Check($name, $ok, $info) { $script:n++; if ($ok) { Write-Host "ok   $name" } else { $script:fail++; Write-Host "FAIL $name : $info" } }
function Agents($pairs) { '{"id":"x","result":{"agents":[' + (($pairs | ForEach-Object { '{"name":"' + $_[0] + '","agent_status":"' + $_[1] + '"}' }) -join ',') + ']}}' }
function Proj($lim) { $p = Join-Path $root ([guid]::NewGuid().ToString('N').Substring(0, 6)); New-Item -ItemType Directory -Force "$p\.firstmate" | Out-Null; if ($lim) { W "$p\.firstmate\limits.json" $lim }; $p }
function Ago($m) { [DateTime]::UtcNow.AddMinutes(-$m).ToString('o') }
function Run($p, $json) { if ($json -like '{*') { $f = Join-Path $p 'agents.json'; W $f $json; $json = $f }; $o = & powershell -NoProfile -ExecutionPolicy Bypass -File $script -Project $p -AgentJson $json; $script:rc = $LASTEXITCODE; (@($o) -join "`n").Trim() }
function Lim($p) { $f = "$p\.firstmate\limits.json"; if (Test-Path $f) { [IO.File]::ReadAllText($f) | ConvertFrom-Json } else { $null } }

$p = Proj ('{"fm-a":{"limit_min":20,"started_utc":"' + (Ago 30) + '"}}')
$r = Run $p (Agents @(,@('fm-a', 'working')))
Check 'over limit: over-time line, exit 1' ($rc -eq 1 -and $r -match '^over time: fm-a 30/20 min -> checkpoint$') "[$r] rc=$rc"
$r = Run $p (Agents @(,@('fm-a', 'working')))
Check 'second watch: (checkpoint sent)' ($rc -eq 1 -and $r -match '^over time: fm-a 3\d/20 min -> checkpoint \(checkpoint sent\)$' -and (Lim $p).'fm-a'.checkpoint_utc) "[$r]"

$p = Proj ('{"fm-a":{"limit_min":20,"started_utc":"' + (Ago 30) + '"}}')
$r = Run $p (Agents @(,@('fm-a', 'blocked')))
Check 'blocked + over: only the over-time line' ($rc -eq 1 -and $r -like 'over time: fm-a*' -and $r -notmatch 'is blocked') "[$r]"
$p = Proj ('{"fm-a":{"limit_min":45,"started_utc":"' + (Ago 5) + '"}}')
$r = Run $p (Agents @(,@('fm-a', 'blocked')))
Check 'blocked within limit: blocked line' ($r -eq 'fm-a is blocked') "[$r]"

$p = Proj ('{"fm-a":{"limit_min":45,"started_utc":"' + (Ago 10) + '"}}')
$r = Run $p (Agents @(,@('fm-a', 'working')))
Check 'within limit: OK, exit 0' ($r -eq 'OK' -and $rc -eq 0) "[$r] rc=$rc"
Check 'done agent past limit: not flagged' ((Run (Proj ('{"fm-a":{"limit_min":1,"started_utc":"' + (Ago 30) + '"}}')) (Agents @(,@('fm-a', 'done')))) -eq 'OK') ''

$p = Proj ('{"fm-a":{"limit_min":45,"started_utc":"' + (Ago 10) + '"},"fm-gone":{"limit_min":20,"started_utc":"' + (Ago 10) + '"}}')
$r = Run $p (Agents @(,@('fm-a', 'working'))); $L = Lim $p
Check 'gone agent pruned, others kept' ($L.'fm-a' -and -not $L.'fm-gone') ([IO.File]::ReadAllText("$p\.firstmate\limits.json"))

$p = Proj ('{"fm-a":{"limit_min":45,"started_utc":"' + (Ago 10) + '"}}')
$r = Run $p 'not json at all'
Check 'herdr bad output: limits.json untouched' ($rc -eq 1 -and $r -match 'herdr unavailable' -and (Lim $p).'fm-a'.limit_min -eq 45) "[$r]"

$p = Proj $null
$r = Run $p (Agents @(,@('fm-a', 'working')))
Check 'no limits.json: OK, no file created' ($r -eq 'OK' -and -not (Test-Path "$p\.firstmate\limits.json")) "[$r]"
W "$p\.firstmate\watch-state.json" ('{"fm-a":"' + (Ago 50) + '"}')
$r = Run $p (Agents @(,@('fm-a', 'working')))
Check 'no entry: old working-for rule' ($rc -eq 1 -and $r -match '^fm-a has been working for 5\d min$') "[$r]"
$p = Proj '{garbage'
$r = Run $p (Agents @(,@('fm-a', 'working')))
Check 'corrupt limits.json: ignored' ($r -eq 'OK') "[$r]"

# vault check: -Restore only while not unlocked
$p = Proj $null
W "$p\.firstmate\guard\vault.ps1" "Add-Content -LiteralPath '$p\vault-args.txt' -Value (`$args -join ' '); 'CHANGED x'`n"
$r = Run $p (Agents @(,@('fm-a', 'idle')))
Check 'no unlock: vault check -Restore, plain line' ($rc -eq 1 -and $r -eq 'CHANGED x' -and (Get-Content "$p\vault-args.txt") -eq 'check -Restore') "[$r] [$(Get-Content "$p\vault-args.txt")]"
Remove-Item "$p\vault-args.txt"; W "$p\.firstmate\guard\unlock.txt" "editing x`n"
$r = Run $p (Agents @(,@('fm-a', 'idle')))
Check 'unlock.txt: vault check without -Restore, line marked' ($rc -eq 1 -and $r -match '(?m)^CHANGED x \(restore skipped: unlocked\)$' -and $r -match 'unlock\.txt present' -and (Get-Content "$p\vault-args.txt") -eq 'check') "[$r] [$(Get-Content "$p\vault-args.txt")]"

Remove-Item -Recurse -Force $root -ErrorAction SilentlyContinue
Write-Host "$($n - $fail)/$n passed"
if ($fail) { exit 1 }
