# qm-board.ps1 - read/edit the crew backlog (.firstmate/backlog.md) with one call and one-line output.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/qm-board.ps1 show [-Project <dir>]
#        ... add <slug> -Status <s> [-Who <text>] [-Note <text>] [-Project <dir>]
#        ... set <slug> <status> [-Who <text>] [-Note <text>] [-Project <dir>]
# Task line: "- [status] slug <em dash> who <em dash> note". Other lines are kept byte-for-byte; line endings preserved.
# Refusals: one line "refused: ...", exit 1. set/add write backlog.md.bak first (set) before changing the file.
param([Parameter(Mandatory, Position = 0)][ValidateSet('show', 'add', 'set')][string]$Command,
      [Parameter(Position = 1)][string]$Slug, [Parameter(Position = 2)][string]$Status,
      [string]$Who, [string]$Note, [string]$Project = '.')
$ErrorActionPreference = 'Stop'
function Refuse($m) { Write-Output "refused: $m"; exit 1 }
$sep = ' ' + [string][char]0x2014 + ' '
$valid = @('queued', 'in-review', 'running', 'blocked-on-captain', 'done', 'done (retired)', 'failed', 'cancelled')
$enc = New-Object Text.UTF8Encoding $false
$file = Join-Path $Project '.firstmate\backlog.md'
$text = ''
if (Test-Path -LiteralPath $file) { $text = [IO.File]::ReadAllText($file, $enc) }
# $body[i] = line text without its terminator; $eol[i] = that line's own terminator ('' only on an unterminated last line)
$body = New-Object 'System.Collections.Generic.List[string]'
$eol = New-Object 'System.Collections.Generic.List[string]'
foreach ($piece in [regex]::Split($text, '(?<=\n)')) {
    if ($piece -eq '') { continue }
    $e = ''; if ($piece.EndsWith("`r`n")) { $e = "`r`n" } elseif ($piece.EndsWith("`n")) { $e = "`n" }
    $body.Add($piece.Substring(0, $piece.Length - $e.Length)); $eol.Add($e)
}
function Parse($l) {
    if ($l -notmatch '^- \[([^\]]+)\] (.*)$') { return $null }
    $parts = [regex]::Split($Matches[2], [regex]::Escape($sep))
    return @{ status = $Matches[1]; slug = $parts[0]; parts = $parts }
}
function Find($s) { @(0..($body.Count - 1) | Where-Object { $body.Count -gt 0 -and ($p = Parse $body[$_]) -and $p.slug -eq $s }) }
function Save() {
    $sb = New-Object Text.StringBuilder
    for ($k = 0; $k -lt $body.Count; $k++) { [void]$sb.Append($body[$k]).Append($eol[$k]) }
    [IO.File]::WriteAllText($file, $sb.ToString(), $enc)
}
if ($Command -eq 'show') {
    $tasks = @($body | Where-Object { Parse $_ } | ForEach-Object { , @((Parse $_).status, $_) })
    $groups = @{}
    foreach ($t in $tasks) { $k = $t[0]; if ($k -eq 'done (retired)') { $k = 'done' }; $groups[$k] = 1 + [int]$groups[$k] }
    $sum = @($groups.GetEnumerator() | Sort-Object @{e = 'Value'; Descending = $true }, Name | ForEach-Object { "$($_.Value) $($_.Name)" }) -join ', '
    Write-Output ("$($tasks.Count) tasks" + $(if ($sum) { ": $sum" } else { '' }))
    $open = @($tasks | Where-Object { @('done', 'done (retired)', 'cancelled') -notcontains $_[0] } | ForEach-Object { $_[1] })
    if ($open.Count -le 13) { $open } else { $open | Select-Object -First 13; Write-Output "+$($open.Count - 13) more" }
    exit 0
}
if (-not $Slug) { Refuse 'slug required' }
if ($Command -eq 'add' -and -not $Status) { Refuse 'add needs -Status' }
if ($Command -eq 'set' -and -not $Status) { Refuse 'set needs a status' }
if ($valid -notcontains $Status) { Refuse "status '$Status' must be one of: $($valid -join ', ')" }
if ($Slug -match '[\r\n]' -or $Slug.Contains($sep)) { Refuse 'bad slug' }
$hits = @(Find $Slug)
if ($Command -eq 'add') {
    if ($hits.Count -gt 0) { Refuse "$Slug already on the board" }
    if (-not (Test-Path -LiteralPath $file)) { New-Item -ItemType Directory -Force -Path (Split-Path -Parent $file) | Out-Null; $body.Add('# Backlog'); $eol.Add("`n") }
    $nl = "- [$Status] $Slug"
    if ($Who) { $nl += $sep + $Who }
    if ($Note) { if (-not $Who) { $nl += $sep + '-' }; $nl += $sep + $Note }
    # new line takes the ending of the last terminated line (LF if none). If the file ends without a terminator,
    # that line gets the new ending and the new line is left unterminated, as before.
    $newEol = "`n"
    for ($k = $eol.Count - 1; $k -ge 0; $k--) { if ($eol[$k] -ne '') { $newEol = $eol[$k]; break } }
    $lastIdx = $eol.Count - 1
    if ($lastIdx -ge 0 -and $eol[$lastIdx] -eq '') { $eol[$lastIdx] = $newEol; $body.Add($nl); $eol.Add('') }
    else { $body.Add($nl); $eol.Add($newEol) }
    Save
    Write-Output "added ${Slug}: $Status"
    exit 0
}
if ($hits.Count -ne 1) { Refuse "$($hits.Count) task lines named $Slug (need exactly 1)" }
$i = $hits[0]; $p = Parse $body[$i]
$whoV = if ($p.parts.Count -gt 1) { $p.parts[1] } else { $null }
$noteV = if ($p.parts.Count -gt 2) { ($p.parts[2..($p.parts.Count - 1)] -join $sep) } else { $null }
if ($PSBoundParameters.ContainsKey('Who')) { $whoV = $Who }
if ($PSBoundParameters.ContainsKey('Note')) { $noteV = $Note }
$nl = "- [$Status] $Slug"
if ($null -ne $noteV -and $null -eq $whoV) { $whoV = '-' }
if ($null -ne $whoV) { $nl += $sep + $whoV }
if ($null -ne $noteV) { $nl += $sep + $noteV }
Copy-Item -LiteralPath $file -Destination "$file.bak" -Force
$body[$i] = $nl
Save
Write-Output "set ${Slug}: $Status"
