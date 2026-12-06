# Tests for qm-doctor.ps1 with fake herdr/claude (.cmd shims printing canned version text). Scratch dirs only.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-doctor.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$script = Join-Path (Split-Path -Parent $here) 'scripts\qm-doctor.ps1'
$root = Join-Path ([IO.Path]::GetTempPath()) ('qmdoc-' + [guid]::NewGuid().ToString('N'))
$utf8 = New-Object Text.UTF8Encoding($false)
New-Item -ItemType Directory -Force $root | Out-Null
$fail = 0; $n = 0
function W($p, $t) { New-Item -ItemType Directory -Force (Split-Path -Parent $p) | Out-Null; [IO.File]::WriteAllText($p, $t, $utf8) }
function Check($name, $ok, $info) { $script:n++; if ($ok) { Write-Host "ok   $name" } else { $script:fail++; Write-Host "FAIL $name : $info" } }

$fake = Join-Path $root 'fake'
W "$fake\herdr.cmd" "@type `"%~dp0herdr.txt`"`r`n"
W "$fake\claude.cmd" "@type `"%~dp0claude.txt`"`r`n"
W "$fake\herdr.txt" "herdr 0.9.5`r`n"
W "$fake\claude.txt" "2.1.337 (Claude Code)`r`n"
$guardPs1 = Join-Path $root 'guard-protect.ps1'; W $guardPs1 '# fake'
$ctxPs1 = Join-Path $root 'qm-context.ps1'; W $ctxPs1 '# fake'

function Run($proj, $herdrEnv, $herdrExe) {
    if ($herdrEnv) { $env:HERDR_ENV = $herdrEnv } else { Remove-Item Env:\HERDR_ENV -ErrorAction SilentlyContinue }
    if (-not $herdrExe) { $herdrExe = Join-Path $fake 'herdr.cmd' }
    $o = & powershell -NoProfile -ExecutionPolicy Bypass -File $script -Project $proj -HerdrExe $herdrExe -ClaudeExe (Join-Path $fake 'claude.cmd')
    $script:rc = $LASTEXITCODE
    return (@($o) -join "`n")
}
function Hooks($ctx) {
    $h = @{ hooks = @{ UserPromptSubmit = @(@{ hooks = @(@{ type = 'command'; command = 'powershell -NoProfile -File "' + $ctx + '"'; timeout = 5 }) });
        PreToolUse = @(@{ matcher = 'Edit'; hooks = @(@{ type = 'command'; command = 'powershell -File "' + ($guardPs1 -replace '\\', '/') + '"' }) }) } }
    return ($h | ConvertTo-Json -Depth 8)
}
# a good project: git repo, .firstmate ignored, hooks + guard + VISION/crew/HANDOFF present
function NewProj([bool]$git = $true) {
    $p = Join-Path $root ('proj ' + [guid]::NewGuid().ToString('N').Substring(0, 5))
    New-Item -ItemType Directory -Force $p | Out-Null
    if ($git) {
        & git -C $p init -q 2>$null | Out-Null
        Add-Content -LiteralPath "$p\.git\info\exclude" -Value '.firstmate/'
    }
    W "$p\VISION.md" 'v'; W "$p\.firstmate\HANDOFF.md" 'h'
    W "$p\.firstmate\crew.md" "# crew`n## Protected files`n- SKILL.md`n"
    W "$p\.firstmate\guard\protect.ps1" '# guard'
    W "$p\.claude\settings.json" (Hooks $ctxPs1)
    return $p
}
function TreeHash($p) {
    $sb = New-Object Text.StringBuilder
    Get-ChildItem -LiteralPath $p -Recurse -Force -File | Sort-Object FullName | ForEach-Object {
        [void]$sb.Append($_.FullName.Substring($p.Length) + ':' + (Get-FileHash -LiteralPath $_.FullName).Hash + "`n") }
    return $sb.ToString()
}

$p = NewProj
$before = TreeHash $p
$r = Run $p '1'
Check 'good project: ready, exit 0' ($rc -eq 0 -and $r -match '(?m)^ready$' -and $r -notmatch 'FIX:' -and $r -notmatch 'hook path missing|hooks missing|guard not') "rc=$rc [$r]"
Check 'branch is reported' ($r -match 'INFO: branch: \S+') $r
Check 'doctor wrote nothing (tree hash incl .git)' ($before -ceq (TreeHash $p)) 'tree changed'

$r = Run (NewProj $false) '1'
Check 'not a git repo: one FIX, exit 1, no cascade' ($rc -eq 1 -and $r -match 'FIX: .*not a git repo' -and $r -notmatch 'not ignored' -and $r -match 'not ready: 1 to fix' -and $r -notmatch 'branch:') "rc=$rc [$r]"

$p = NewProj; Set-Content "$p\.git\info\exclude" '# nothing'
$r = Run $p '1'
Check '.firstmate not ignored: FIX with the fix' ($rc -eq 1 -and $r -match 'FIX: \.firstmate/ is not ignored.*\.git/info/exclude') "rc=$rc [$r]"

Set-Content "$fake\herdr.txt" 'herdr 0.9.4'
$r = Run (NewProj) '1'
Check 'herdr 0.9.4: FIX' ($rc -eq 1 -and $r -match 'FIX: herdr 0\.9\.4') "rc=$rc [$r]"
Set-Content "$fake\herdr.txt" 'herdr 0.9.10'
$r = Run (NewProj) '1'
Check 'herdr 0.9.10 is newer than 0.9.5 (not string compare)' ($rc -eq 0 -and $r -notmatch 'FIX') "rc=$rc [$r]"
Set-Content "$fake\herdr.txt" 'herdr 0.9.5'

$r = Run (NewProj) '1' (Join-Path $root 'no-such-herdr.exe')
Check 'herdr missing: one FIX, no exception' ($rc -eq 1 -and $r -match 'FIX: herdr not found' -and $r -notmatch 'Exception|At line') "rc=$rc [$r]"

$r = Run (NewProj) $null
Check 'HERDR_ENV unset: FIX' ($rc -eq 1 -and $r -match 'FIX: not inside Herdr') "rc=$rc [$r]"

Set-Content "$fake\claude.txt" '2.1.100 (Claude Code)'
$r = Run (NewProj) '1'
Check 'old claude: INFO only, still ready' ($rc -eq 0 -and $r -match 'INFO: claude 2\.1\.100' -and $r -match '(?m)^ready$') "rc=$rc [$r]"
Set-Content "$fake\claude.txt" '2.1.337 (Claude Code)'

$p = NewProj; W "$p\.claude\settings.json" (Hooks (Join-Path $root 'moved\qm-context.ps1'))
$r = Run $p '1'
Check 'hook path missing: INFO names the path' ($rc -eq 0 -and $r -match 'INFO: hook path missing: .*moved') "rc=$rc [$r]"

$p = NewProj; Remove-Item "$p\.claude" -Recurse -Force
$r = Run $p '1'
Check 'no settings.json: INFO run install-handoff' ($rc -eq 0 -and $r -match 'INFO: handoff hooks missing.*install-handoff\.ps1 -Project') "rc=$rc [$r]"

$p = NewProj; W "$p\.claude\settings.json" '{ not json'
$r = Run $p '1'
Check 'bad settings.json: INFO, no crash' ($rc -eq 0 -and $r -match 'INFO: .*not valid JSON' -and $r -match '(?m)^ready$') "rc=$rc [$r]"

$p = NewProj; W "$p\.firstmate\crew.md" "# crew`nno section`n"
$r = Run $p '1'
Check 'crew.md without Protected files: FIX' ($rc -eq 1 -and $r -match 'FIX: .*Protected files') "rc=$rc [$r]"

$p = NewProj; Remove-Item "$p\VISION.md"; Remove-Item "$p\.firstmate\guard" -Recurse
$r = Run $p '1'
Check 'no VISION.md: INFO first voyage' ($rc -eq 0 -and $r -match 'INFO: first voyage: VISION\.md') "rc=$rc [$r]"
Check 'no guard: INFO guard not installed' ($r -match 'INFO: guard not installed') $r

$r = Run (NewProj) '1'
Check '.firstmate/HANDOFF.md present: no HANDOFF first-voyage INFO' ($r -notmatch 'first voyage: .*HANDOFF\.md') $r
$p = NewProj; Remove-Item "$p\.firstmate\HANDOFF.md"
$r = Run $p '1'
Check '.firstmate/HANDOFF.md absent: INFO first voyage' ($r -match 'INFO: first voyage: \.firstmate/HANDOFF\.md') $r

Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "$($n - $fail)/$n passed"
if ($fail) { exit 1 }
