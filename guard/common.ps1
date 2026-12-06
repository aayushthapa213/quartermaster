# Shared helpers for the firstmate guard (protect.ps1) and vault (vault.ps1).
# Dot-source this file; it defines functions only. Windows PowerShell 5.1 compatible.

$script:UnlockMinutes = 10

function Get-FmRoot {
    param([string]$Hint)
    # Installed guard scripts live in <root>\.firstmate\guard: that is the most reliable answer.
    $here = [IO.Path]::GetFullPath($PSScriptRoot)
    if ($here -match '\\\.firstmate\\guard$') { return [IO.Path]::GetFullPath((Join-Path $here '..\..')) }
    if ($env:CLAUDE_PROJECT_DIR) { return [IO.Path]::GetFullPath($env:CLAUDE_PROJECT_DIR) }
    if ($Hint) { return [IO.Path]::GetFullPath($Hint) }
    return (Get-Location).Path
}

function ConvertTo-FmRel {
    # Path -> root-relative, backslash-separated, or $null if outside the root.
    param([string]$Root, [string]$Path)
    if (-not $Path) { return $null }
    $p = $Path -replace '/', '\'
    if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $Root $p }
    try { $full = [IO.Path]::GetFullPath($p) } catch { return $null }
    $r = $Root.TrimEnd('\') + '\'
    if ($full.StartsWith($r, [StringComparison]::OrdinalIgnoreCase)) { return $full.Substring($r.Length) }
    return $null
}

# Paths the guard always protects, whatever crew.md says. The guard scripts, the vault and
# the hook config must not be editable by a crewmate, or the guard could be switched off.
$script:FmBuiltIn = @(
    '.firstmate\guard\protect.ps1',
    '.firstmate\guard\vault.ps1',
    '.firstmate\guard\common.ps1',
    '.firstmate\vault\*',
    '.claude\settings.json',
    'VISION.md'   # the vision is fixed once written, whatever crew.md says (crew.md also lists it so the vault backs it up)
)
# Not .firstmate\crew.md: the first mate edits it all the time (Decisions, roster), and the vault check already reports dropped entries.

function Get-FmProtected {
    # Entries from the "## Protected files" section of .firstmate/crew.md, root-relative.
    # Entries may use wildcards (* ? []); "*" also crosses folders, so "*\package.json" means any package.json.
    param([string]$Root)
    $crew = Join-Path $Root '.firstmate\crew.md'
    $list = New-Object System.Collections.Generic.List[string]
    if (Test-Path -LiteralPath $crew) {
        $in = $false
        foreach ($line in [IO.File]::ReadAllLines($crew)) {
            if ($line -match '^\s*##\s+Protected files') { $in = $true; continue }
            if ($in -and $line -match '^\s*#{1,2}\s') { break }
            if ($in -and $line -match '^\s*[-*]\s+(.+)$') {
                $e = $Matches[1]
                $e = ($e -split ('\s+(' + [char]0x2014 + '|--|#)\s+'))[0]          # drop trailing comments
                $e = $e.Trim().Trim('`').Trim()
                if (-not $e -or $e -match '[<>]') { continue } # template placeholders
                $e = ($e -replace '/', '\') -replace '^(\.\\)+', ''
                $list.Add($e)
            }
        }
    }
    return $list.ToArray()   # callers wrap in @() so a single entry stays an array
}

function Test-FmMatch {
    param([string]$Rel, [string]$Entry)
    if ($Entry -match '[\*\?\[]') { return ($Rel -like $Entry) }
    if ($Rel -ieq $Entry) { return $true }
    # an entry naming a folder protects everything under it
    return $Rel.StartsWith($Entry.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)
}

function Get-FmUnlocked {
    # Root-relative paths opened by .firstmate/guard/unlock.txt, if it was written in the last 10 minutes.
    param([string]$Root)
    $u = Join-Path $Root '.firstmate\guard\unlock.txt'
    if (-not (Test-Path -LiteralPath $u)) { return @() }
    $age = (Get-Date) - (Get-Item -LiteralPath $u).LastWriteTime
    if ($age.TotalMinutes -gt $script:UnlockMinutes) { return @() }
    $out = @()
    foreach ($l in [IO.File]::ReadAllLines($u)) {
        $l = $l.Trim()
        if (-not $l -or $l.StartsWith('#')) { continue }
        $rel = ConvertTo-FmRel $Root $l
        if ($rel) { $out += $rel }
    }
    return $out
}

function Get-FmProtectedFiles {
    # Expands the crew.md entries into the existing files they cover (not the built-ins).
    param([string]$Root)
    $files = @{}
    foreach ($e in (Get-FmProtected $Root)) {
        if ($e -match '[\*\?\[]') {
            Get-ChildItem -LiteralPath $Root -Recurse -File -Force -ErrorAction SilentlyContinue |
                Where-Object { $_.FullName -notmatch '\\(\.git|node_modules|\.firstmate\\(vault|archive))\\' } |
                ForEach-Object {
                    $rel = ConvertTo-FmRel $Root $_.FullName
                    if ($rel -and ($rel -like $e)) { $files[$rel.ToLower()] = $rel }
                }
        } else {
            $p = Join-Path $Root $e
            if (Test-Path -LiteralPath $p -PathType Container) {
                Get-ChildItem -LiteralPath $p -Recurse -File -Force | ForEach-Object {
                    $rel = ConvertTo-FmRel $Root $_.FullName; $files[$rel.ToLower()] = $rel }
            } else {
                $files[$e.ToLower()] = $e   # listed even if missing, so check reports it
            }
        }
    }
    return @($files.Values | Sort-Object)
}
