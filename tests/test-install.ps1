# Tests for install-handoff.ps1 on a scratch project. Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-install.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$script = Join-Path (Split-Path -Parent $here) 'scripts\install-handoff.ps1'
$root = Join-Path ([IO.Path]::GetTempPath()) ('qminst-' + [guid]::NewGuid().ToString('N'))
$p = Join-Path $root 'proj'; New-Item -ItemType Directory -Force "$p\.claude" | Out-Null
$f = "$p\.claude\settings.json"
[IO.File]::WriteAllText($f, '{"permissions":{"allow":["Bash(ls)"]},"hooks":{"SessionStart":[{"matcher":"startup","hooks":[{"type":"command","command":"echo mine"}]}]}}')
$fail = 0
function Chk($n, $c) { if ($c) { Write-Host "ok   $n" } else { $script:fail++; Write-Host "FAIL $n" } }
function Inst($a) { $o = & powershell -NoProfile -ExecutionPolicy Bypass -File $script @a; $script:ex = $LASTEXITCODE; ($o -join "`n") }
$o1 = Inst @('-Project', $p)
Chk 'first run exit 0' ($ex -eq 0)
$h1 = [IO.File]::ReadAllText($f); $hash1 = $h1.GetHashCode()
$o2 = Inst @('-Project', $p)
Chk 'second run adds nothing' ($o2 -like 'OK: nothing to add*')
Chk 'file unchanged on second run' ([IO.File]::ReadAllText($f).GetHashCode() -eq $hash1)
$j = $h1 | ConvertFrom-Json
Chk 'existing permissions kept' ($j.permissions.allow[0] -eq 'Bash(ls)')
Chk 'existing hook kept + ours (2 SessionStart entries)' (@($j.hooks.SessionStart).Count -eq 2)
Chk 'one UserPromptSubmit' (@($j.hooks.UserPromptSubmit).Count -eq 1)
Chk 'one PostToolBatch' (@($j.hooks.PostToolBatch).Count -eq 1)
Chk 'hook array nested (not flattened)' (@($j.hooks.UserPromptSubmit[0].hooks).Count -eq 1 -and $j.hooks.UserPromptSubmit[0].hooks[0].timeout -eq 5)
Chk 'session hook has -Session' ($j.hooks.SessionStart[1].hooks[0].command -like '*qm-context.ps1" -Session')
Chk 'autoCompactWindow 350000' ($j.autoCompactWindow -eq 350000)
Chk 'bak exists with original' ((Test-Path "$f.bak") -and ([IO.File]::ReadAllText("$f.bak") -like '*echo mine*') -and ([IO.File]::ReadAllText("$f.bak") -notlike '*qm-context*'))
Chk 'no BOM' ([IO.File]::ReadAllBytes($f)[0] -eq 123)
# refusals
$null = Inst @('-Project', $env:USERPROFILE); Chk 'refuses home' ($ex -eq 1)
$null = Inst @('-Project', "$env:USERPROFILE\.claude"); Chk 'refuses ~/.claude' ($ex -eq 1)
# fresh project, window from crew.md (200000 -> raised to 100000), -Local
$q = Join-Path $root 'p2'; New-Item -ItemType Directory -Force "$q\.firstmate" | Out-Null
Set-Content "$q\.firstmate\crew.md" 'Context window: 200000' -Encoding ASCII
$o3 = Inst @('-Project', $q, '-Local')
Chk 'local file created, no bak' ((Test-Path "$q\.claude\settings.local.json") -and -not (Test-Path "$q\.claude\settings.local.json.bak"))
Chk 'window floor 100000' ((Get-Content "$q\.claude\settings.local.json" -Raw | ConvertFrom-Json).autoCompactWindow -eq 100000)
Remove-Item -Recurse -Force $root
if ($fail) { Write-Host "$fail failed"; exit 1 } else { Write-Host 'all passed' }
