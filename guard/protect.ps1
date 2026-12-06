# firstmate guard: Claude Code PreToolUse hook.
# Blocks Edit/Write/NotebookEdit on protected files, and shell commands that both mention a
# protected file and contain a command that can change or delete files.
# Protected = the "## Protected files" list in .firstmate/crew.md + the built-ins in common.ps1.
# To open a path for 10 minutes, the first mate (with the captain's OK) writes it, one per line,
# to .firstmate/guard/unlock.txt using the Write tool.
# Exit 0 = allow, exit 2 = block (the reason on stderr goes back to the agent).

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

function Block([string]$why) {
    [Console]::Error.WriteLine("firstmate guard: $why Protected files change only with the captain's OK: the first mate backs the file up (vault.ps1 snapshot), writes its path to .firstmate/guard/unlock.txt (opens it for $script:UnlockMinutes minutes), makes the change, then runs vault.ps1 snapshot again. Crewmates: stop and report BLOCKED.")
    exit 2
}

try {
    [Console]::InputEncoding = [Text.Encoding]::UTF8
    $raw = [Console]::In.ReadToEnd()
    $evt = $raw | ConvertFrom-Json
} catch {
    [Console]::Error.WriteLine("firstmate guard: could not read hook input ($($_.Exception.Message)); allowing.")
    exit 0
}

$root = Get-FmRoot $evt.cwd
$entries = @(Get-FmProtected $root) + $script:FmBuiltIn
$unlocked = @(Get-FmUnlocked $root)

function Test-Protected([string]$rel) {
    foreach ($e in $entries) { if (Test-FmMatch $rel $e) { return $e } }
    return $null
}
function Test-Unlocked([string]$rel) {
    foreach ($u in $unlocked) { if (Test-FmMatch $rel $u) { return $true } }
    return $false
}

$tool = [string]$evt.tool_name
$in = $evt.tool_input

# --- File tools -------------------------------------------------------------------------
if ($tool -in @('Edit', 'Write', 'MultiEdit', 'NotebookEdit')) {
    $path = $in.file_path
    if (-not $path) { $path = $in.notebook_path }
    $rel = ConvertTo-FmRel $root $path
    if (-not $rel) { exit 0 }
    if ($rel -ieq '.firstmate\guard\unlock.txt') { exit 0 }   # the first mate's unlock switch
    $hit = Test-Protected $rel
    if ($hit -and -not (Test-Unlocked $rel)) { Block "$tool on '$rel' is blocked (protected by '$hit')." }
    exit 0
}

# --- Shell tools ------------------------------------------------------------------------
if ($tool -in @('Bash', 'PowerShell')) {
    $cmd = [string]$in.command
    if (-not $cmd) { exit 0 }

    # Commands that can change or delete files. Deliberately broad: they only block when the
    # same command also mentions a protected path.
    $destructive = @(
        '(?i)(^|[\s;&|(`])(rm|rmdir|del|erase|rd|mv|move|ren|rename|cp|copy|xcopy|robocopy|truncate|tee|shred|unlink|ln|chmod|attrib|icacls|install)(\.exe)?(?=\s|$)',
        '(?i)\b(Remove-Item|Move-Item|Rename-Item|Copy-Item|Set-Content|Add-Content|Clear-Content|Out-File|New-Item|Clear-Item|Set-Item|Export-\w+)\b',
        '(?i)(^|[\s;&|(])(ri|mi|rni|cpi|sc|ac|clc|cli|ni)(?=\s)',
        '(?i)\[(System\.)?IO\.(File|Directory|FileInfo|DirectoryInfo)\]::\w*(Write|Delete|Move|Copy|Replace|Append|Create|Open)',
        '(?i)\b(sed|perl|ruby)\b[^|;&]*\s-[a-z]*i',
        '(?i)\bgit\s+(rm|mv|checkout|restore|reset|clean|stash|apply|am|cherry-pick|revert|merge|rebase|pull|switch|filter-branch|update-index)\b',
        '(^|[^0-9&=\-<>])>{1,2}(?!&)',                     # shell redirection (not 2>&1, ->, =>)
        '(?i)\b(python|python3|py|node|deno|bun|pwsh|powershell)\b.*\b(-c|-e|--eval|-Command)\b'  # inline scripts
    )
    $isDestructive = $false
    foreach ($re in $destructive) { if ($cmd -match $re) { $isDestructive = $true; break } }
    if (-not $isDestructive) { exit 0 }

    $norm = ($cmd -replace '/', '\').ToLower()
    $rootLow = $root.ToLower().TrimEnd('\') + '\'

    # What a mention of each entry looks like in a command: the full root-relative path, and
    # the bare file name when it is specific enough (has a dot, no wildcard).
    foreach ($e in $entries) {
        $needles = @()
        $plain = ($e -replace '\\\*$', '').ToLower()          # 'folder\*' -> 'folder'
        if ($plain -notmatch '[\*\?\[]') {
            $needles += $plain
            $leaf = Split-Path $plain -Leaf
            if ($leaf -ne $plain -and $leaf -match '\.') { $needles += $leaf }
            if ($plain -notmatch '\\') { $needles += $plain }
        } else {
            $leaf = Split-Path $plain -Leaf                     # '*\package.json' -> 'package.json'
            if ($leaf -notmatch '[\*\?\[]') { $needles += $leaf }
        }
        foreach ($n in ($needles | Select-Object -Unique)) {
            if (-not $n) { continue }
            $pat = '(^|[\s"''`=:\\(])' + [regex]::Escape($n) + '($|[\s"''`;|&)\\,])'
            $pat2 = [regex]::Escape($rootLow + $n)
            if ($norm -match $pat -or $norm -match $pat2) {
                # Allowed if every protected path this entry names is currently unlocked.
                if (Test-Unlocked $plain) { continue }
                Block "this $tool command could change protected '$e' (matched '$n')."
            }
        }
    }
    exit 0
}

exit 0
