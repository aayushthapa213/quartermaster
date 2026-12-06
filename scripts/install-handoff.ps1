# install-handoff.ps1 - add the handoff hooks and the 35% auto-compact window to a PROJECT's Claude Code settings.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/install-handoff.ps1 -Project <dir> [-Local] [-Window <tokens>] [-DryRun]
#   -Local   write .claude/settings.local.json (not committed) instead of .claude/settings.json; use it for a shared repo.
#   -Window  the first mate model's context window (default: "Context window:" line in <dir>/.firstmate/crew.md, else 1000000).
# Adds: UserPromptSubmit + PostToolBatch -> qm-context.ps1; SessionStart (startup|resume|clear|compact) -> qm-context.ps1 -Session;
#       autoCompactWindow and env CLAUDE_CODE_AUTO_COMPACT_WINDOW = 35% of the window (min 100000).
# Idempotent (a hook is present if its command string is already there). Backs the file up to <file>.bak first, only if it exists
# and something changes. Never touches ~/.claude/settings.json; refuses -Project = home or ~/.claude.
param([Parameter(Mandatory = $true)][string]$Project, [switch]$Local, [int]$Window = 0, [switch]$DryRun)
$ErrorActionPreference = 'Stop'
function Norm([string]$p) { [IO.Path]::GetFullPath($p).TrimEnd('\', '/') }
function Fail([string]$m) { Write-Output "REFUSED: $m"; exit 1 }

$proj = Norm $Project
if (-not (Test-Path -LiteralPath $proj -PathType Container)) { Fail "project folder not found: $proj" }
$home1 = Norm $env:USERPROFILE
$cl = Norm (Join-Path $home1 '.claude')
if ($proj -ieq $home1 -or $proj -ieq $cl) { Fail "project resolves to home or ~/.claude ($proj)" }
$name = 'settings.json'; if ($Local) { $name = 'settings.local.json' }
$dir = Join-Path $proj '.claude'
$target = Norm (Join-Path $dir $name)
if ($target -ieq (Norm (Join-Path $cl 'settings.json'))) { Fail 'target is ~/.claude/settings.json' }

$skill = Norm (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) '..')
$ctx = Join-Path $skill 'scripts\qm-context.ps1'
if (-not (Test-Path -LiteralPath $ctx -PathType Leaf)) { Fail "missing $ctx" }
$base = 'powershell -NoProfile -ExecutionPolicy Bypass -File "' + $ctx + '"'

# window: crew.md line, then -Window, then 1,000,000
$win = 0
$crew = Join-Path $proj '.firstmate\crew.md'
if (Test-Path -LiteralPath $crew -PathType Leaf) {
    $m = Select-String -LiteralPath $crew -Pattern '^\s*Context window:\s*([0-9][0-9_,]*)' | Select-Object -First 1
    if ($m) { $win = [int](($m.Matches[0].Groups[1].Value) -replace '[_,]', '') }
}
$src = 'crew.md'
if ($win -le 0) { $win = $Window; $src = '-Window' }
if ($win -le 0) { $win = 1000000; $src = 'default' }
$acw = [int]([math]::Floor($win * 0.35 / 1000) * 1000)
$note = ''
if ($acw -lt 100000) { $acw = 100000; $note = ' (raised to the 100000 minimum: more than 35% of this window)' }

# load existing settings as dictionaries (easy to mutate)
Add-Type -AssemblyName System.Web.Extensions
$ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
$ser.MaxJsonLength = [int]::MaxValue
$exists = Test-Path -LiteralPath $target -PathType Leaf
$orig = ''
if ($exists) { $orig = [IO.File]::ReadAllText($target) }
$cfg = $null
if ($orig.Trim()) { try { $cfg = $ser.DeserializeObject($orig) } catch { Fail "existing $target is not valid JSON; left untouched" } }
if ($null -eq $cfg) { $cfg = New-Object 'System.Collections.Generic.Dictionary[string,object]' }
$added = New-Object System.Collections.Generic.List[string]

function Ensure-Hook($cfg, [string]$event, [string]$matcher, [string]$cmd) {
    if (-not $cfg.ContainsKey('hooks')) { $cfg['hooks'] = New-Object 'System.Collections.Generic.Dictionary[string,object]' }
    $hk = $cfg['hooks']
    if (-not $hk.ContainsKey($event)) { $hk[$event] = New-Object System.Collections.ArrayList }
    $list = New-Object System.Collections.ArrayList
    foreach ($x in $hk[$event]) { [void]$list.Add($x) }
    foreach ($entry in $list) {
        if ($entry.ContainsKey('hooks')) { foreach ($h in $entry['hooks']) { if ($h.ContainsKey('command') -and $h['command'] -eq $cmd) { return $false } } }
    }
    $h = New-Object 'System.Collections.Generic.Dictionary[string,object]'
    $h['type'] = 'command'; $h['command'] = $cmd; $h['timeout'] = 5
    $e = New-Object 'System.Collections.Generic.Dictionary[string,object]'
    if ($matcher) { $e['matcher'] = $matcher }
    $e['hooks'] = New-Object System.Collections.ArrayList
    [void]$e['hooks'].Add($h)
    [void]$list.Add($e)
    $hk[$event] = $list
    return $true
}
if (Ensure-Hook $cfg 'UserPromptSubmit' '' $base) { $added.Add('hook UserPromptSubmit') }
if (Ensure-Hook $cfg 'PostToolBatch' '' $base) { $added.Add('hook PostToolBatch') }
if (Ensure-Hook $cfg 'SessionStart' 'startup|resume|clear|compact' ($base + ' -Session')) { $added.Add('hook SessionStart') }

# 35% window: set only when absent (never override the captain's own value)
$wanted = [string]$acw
if (-not $cfg.ContainsKey('autoCompactWindow')) { $cfg['autoCompactWindow'] = $acw; $added.Add("autoCompactWindow=$acw") }
if (-not $cfg.ContainsKey('env')) { $cfg['env'] = New-Object 'System.Collections.Generic.Dictionary[string,object]' }
if (-not $cfg['env'].ContainsKey('CLAUDE_CODE_AUTO_COMPACT_WINDOW')) { $cfg['env']['CLAUDE_CODE_AUTO_COMPACT_WINDOW'] = $wanted; $added.Add("env CLAUDE_CODE_AUTO_COMPACT_WINDOW=$wanted") }

if ($added.Count -eq 0) { Write-Output "OK: nothing to add, $target already has the handoff hooks and window"; exit 0 }
if ($DryRun) { Write-Output "DRYRUN: would add to ${target}: $($added -join '; ')"; exit 0 }

New-Item -ItemType Directory -Force $dir | Out-Null
if ($exists) { Copy-Item -LiteralPath $target -Destination ($target + '.bak') -Force }
$json = $cfg | ConvertTo-Json -Depth 20
[IO.File]::WriteAllText($target, $json + "`n", (New-Object System.Text.UTF8Encoding($false)))
Write-Output "OK: $target updated: $($added -join '; ')"
Write-Output "Window $win tokens (from $src), 35% = $acw$note. File chosen: $name."
if ($exists) { Write-Output "Backup: $target.bak" }
exit 0
