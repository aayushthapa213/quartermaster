# qm-handoff.ps1 - keep the mechanical parts of .firstmate/HANDOFF.md current (saves the first mate output tokens).
#   refresh [-Project <dir>]   rewrites ONLY: the (updated ...) stamp, the Crew table body, the Watch "Cron job id:" value
#                              (when the newest backlog cron id is not in the file, or the same id's deleted state changed; a file id
#                              that no backlog watch line names is left alone), the State of main "(...)" part.
#   decision "<text>" [-Project <dir>]   inserts "- <date>: <text>" under "## Decisions"; refuses (exit 1) past 120 lines.
# -AgentJson: JSON string or file path replacing `herdr agent list` (tests). Backs up to HANDOFF.md.bak. UTF-8, no BOM, line endings kept.
param([Parameter(Mandatory, Position = 0)][ValidateSet('refresh', 'decision')][string]$Action,
      [Parameter(Position = 1)][string]$Text = '', [string]$Project = '.', [string]$AgentJson)
$ErrorActionPreference = 'Stop'
$fm = Join-Path $Project '.firstmate'
$file = Join-Path $fm 'HANDOFF.md'
if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { Write-Output "refused: no $file"; exit 1 }
$enc = New-Object Text.UTF8Encoding $false
$src = [IO.File]::ReadAllText($file, $enc)
$nl = "`n"; if ($src.Contains("`r`n")) { $nl = "`r`n" }
# lines keep their own terminator, so untouched lines stay byte-identical
$Lines = New-Object 'System.Collections.Generic.List[string]'
foreach ($p in [regex]::Split($src, '(?<=\n)')) { if ($p -ne '') { $Lines.Add($p) } }
function Eol($s) { if ($s.EndsWith("`r`n")) { "`r`n" } elseif ($s.EndsWith("`n")) { "`n" } else { '' } }
function Body($s) { $s.TrimEnd("`r", "`n") }
function Find($pat) { for ($i = 0; $i -lt $Lines.Count; $i++) { if ((Body $Lines[$i]) -match $pat) { return $i } }; return -1 }
function SecEnd($i) { $j = $i + 1; while ($j -lt $Lines.Count -and $Lines[$j] -notmatch '^## ') { $j++ }; return $j }
function Gt { $ErrorActionPreference = 'Continue'; & git -C $Project @args 2>$null }
function Save {
    Copy-Item -LiteralPath $file -Destination "$file.bak" -Force
    [IO.File]::WriteAllText($file, (-join $Lines), $enc)
}

if ($Action -eq 'decision') {
    if (-not $Text.Trim()) { Write-Output 'refused: decision text is empty'; exit 1 }
    $h = Find '^## Decisions\b'
    if ($h -lt 0) { Write-Output 'refused: no "## Decisions" heading in HANDOFF.md'; exit 1 }
    if ($Lines.Count + 1 -gt 120) { Write-Output "refused: HANDOFF.md would be $($Lines.Count + 1) lines (max 120); prune old Decisions or Lessons first"; exit 1 }
    $Lines.Insert($h + 1, ('- ' + (Get-Date -Format 'yyyy-MM-dd') + ': ' + $Text.Trim() + $nl))
    Save
    Write-Output "decision added ($($Lines.Count) lines)"
    exit 0
}

# ---- refresh ----
# stamp (first line)
if ($Lines.Count -gt 0) {
    $b = Body $Lines[0]
    if ($b -match '\(updated [^)]*\)') { $Lines[0] = ($b -replace '\(updated [^)]*\)', ('(updated ' + (Get-Date -Format 'yyyy-MM-dd HH:mm') + ')')) + (Eol $Lines[0]) }
}
# backlog (newest line last)
$bl = @()
$blf = Join-Path $fm 'backlog.md'
if (Test-Path -LiteralPath $blf -PathType Leaf) { $bl = @([IO.File]::ReadAllLines($blf, $enc)) }

# crew
$crewN = '?'
$h = Find '^## Crew\b'
if ($h -ge 0) {
    $agents = $null
    try {
        if ($AgentJson) { if (Test-Path -LiteralPath $AgentJson -PathType Leaf) { $raw = [IO.File]::ReadAllText($AgentJson) } else { $raw = $AgentJson } }
        else { $raw = (& herdr agent list | Out-String); if ($LASTEXITCODE -ne 0) { throw "exit $LASTEXITCODE" } }
        $agents = @(($raw | ConvertFrom-Json).result.agents | Where-Object { $_ -and $_.name -like 'fm-*' })
    } catch { $agents = $null }   # herdr unavailable: leave the table alone
    $sep = -1; $e = SecEnd $h
    for ($i = $h + 1; $i -lt $e; $i++) { if ((Body $Lines[$i]) -match '^\|\s*-{2,}') { $sep = $i; break } }
    if ($null -ne $agents -and $sep -ge 0) {
        $wts = @(); $cur = $null
        foreach ($l in @(Gt worktree list --porcelain) + '') {
            if ($l -like 'worktree *') { $cur = @{ p = $l.Substring(9).Replace('/', '\').TrimEnd('\').ToLowerInvariant(); b = '-' } }
            elseif ($l -like 'branch *' -and $cur) { $cur.b = $l.Substring(7) -replace '^refs/heads/', '' }
            elseif ($l -eq '' -and $cur) { $wts += , $cur; $cur = $null }
        }
        $esc = { param($v) ([string]$v).Replace('|', '\|') }
        $rows = @()
        foreach ($a in $agents) {
            $slug = ([string]$a.name).Substring(3)
            $br = '-'; $cw = ([string]$a.cwd).Replace('/', '\').TrimEnd('\').ToLowerInvariant()
            foreach ($w in $wts) { if ($cw -and $w.p -eq $cw) { $br = $w.b } }
            $model = '-'
            $mm = @($bl | Where-Object { $_ -match ('fm-' + [regex]::Escape($slug) + '/([A-Za-z0-9._-]+)') } | ForEach-Object { $Matches[1] })
            if ($mm.Count -gt 0) { $model = $mm[$mm.Count - 1] }
            $rows += '| ' + ((@($a.name, $slug, $a.agent_status, $a.tab_id, $br, $model) | ForEach-Object { & $esc $_ }) -join ' | ') + ' |'
        }
        $crewN = $rows.Count
        if ($rows.Count -eq 0) { $rows = @('| (none) | - | all retired | - | - | - |') }
        $s = $sep + 1; while ($s -lt $Lines.Count -and (Body $Lines[$s]) -match '^\|') { $s++ }
        $Lines.RemoveRange($sep + 1, $s - $sep - 1)
        $k = $sep + 1; foreach ($r in $rows) { $Lines.Insert($k, $r + $nl); $k++ }
    }
}

# watch: target = newest "watch: cron <id>" backlog line (id + deleted state). Compared with the file's own Cron line:
#   (b) same id: rewrite only when the deleted state differs
#   (c) a different id that is on no backlog "watch: cron" line: leave (hand-written, fresher)
#   (d) otherwise: rewrite when the target id is not anywhere in the file
$h = Find '^## Watch\b'
$last = @($bl | Where-Object { $_ -match 'watch: cron ([0-9a-f]+)' })
if ($h -ge 0 -and $last.Count -gt 0) {
    $null = $last[$last.Count - 1] -match 'watch: cron ([0-9a-f]+)(.*)$'
    $id = $Matches[1]; $del = $Matches[2] -match '\bdeleted\b'
    $e = SecEnd $h
    $ci = -1
    for ($i = $h + 1; $i -lt $e; $i++) { if ((Body $Lines[$i]) -match 'Cron job id:') { $ci = $i; break } }
    $fid = ''; $fdel = $false
    if ($ci -ge 0 -and (Body $Lines[$ci]) -match 'Cron job id:\s*(?:none \()?([0-9a-f]{6,})') {
        $fid = $Matches[1]; $fdel = [bool]((Body $Lines[$ci]) -match 'Cron job id:\s*none \(')
    }
    if ($fid -eq $id) { $rewrite = ($fdel -ne $del) }
    elseif ($fid -and -not ($bl | Where-Object { $_ -match ('watch: cron ' + $fid + '(?![0-9a-f])') })) { $rewrite = $false }
    else { $rewrite = -not ((-join $Lines).Contains($id)) }
    if ($rewrite -and $ci -ge 0) {
        $v = $id; if ($del) { $v = "none ($id deleted)" }
        $b = Body $Lines[$ci]
        $Lines[$ci] = ($b -replace '(Cron job id:\s*)(none \([^)]*\)|<[^>]*>|[^\s.]+)', ('${1}' + $v)) + (Eol $Lines[$ci])
    }
}

# state of main
$sha = ''
$h = Find '^## State of main\b'
try { $sha = ((Gt rev-parse --short HEAD) | Out-String).Trim() } catch { }
if ($sha -and $h -ge 0) {
    $st = "local, $sha"
    $null = Gt rev-parse --verify -q origin/main
    if ($LASTEXITCODE -eq 0) {
        $n = [int](((Gt rev-list --count origin/main..HEAD) | Out-String).Trim())
        if ($n -eq 0) { $st = "pushed, $sha" } else { $st = "local, $n ahead, $sha" }
    }
    $b = Body $Lines[$h]
    if ($b -match '\([^)]*\)\s*$') { $b = $b -replace '\([^)]*\)\s*$', "($st)" } else { $b = $b.TrimEnd() + " ($st)" }
    $Lines[$h] = $b + (Eol $Lines[$h])
}

Save
$warn = ''; if ($Lines.Count -gt 120) { $warn = " WARN: $($Lines.Count) lines (max 120), prune" }
if (-not $sha) { $sha = '-' }
Write-Output "handoff refreshed: crew $crewN, main $sha$warn"
