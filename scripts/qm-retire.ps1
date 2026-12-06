# qm-retire.ps1 - archive a finished crewmate, close its tab, remove its worktree, mark the backlog.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/qm-retire.ps1 <slug> -Project <dir> [-DryRun] [-Force]
# Refuses (one line, exit 1) if the report is missing or not STATUS: done (unless -Force), or the worktree is dirty.
# -AgentJson: JSON string or file path replacing `herdr agent list` (for tests). -DryRun prints the actions only.
param([Parameter(Mandatory)][string]$Slug, [string]$Project = '.', [string]$AgentJson, [switch]$DryRun, [switch]$Force)
$ErrorActionPreference = 'Stop'
function Refuse($m) { Write-Output "refused $Slug`: $m"; exit 1 }

$fm = Join-Path $Project '.firstmate'
$report = Join-Path $fm "reports\$Slug.md"
if (-not (Test-Path -LiteralPath $report)) { Refuse "no report at $report" }
$isDone = @(Get-Content -LiteralPath $report -Encoding UTF8 | Where-Object { $_ -match '^\W*STATUS\W*:?\W*done\W*$' }).Count -gt 0
if (-not $isDone -and -not $Force) { Refuse 'report STATUS is not done (use -Force once the captain has seen it)' }

# backlog: exactly one "- [" line mentioning the slug
$backlog = Join-Path $fm 'backlog.md'
if (-not (Test-Path -LiteralPath $backlog)) { Refuse 'no backlog.md' }
$pat = '(?<![\w-])' + [regex]::Escape($Slug) + '(?![\w-])'
$blLines = @(Get-Content -LiteralPath $backlog -Encoding UTF8)
$hits = @(0..($blLines.Count - 1) | Where-Object { $blLines[$_] -match '^- \[' -and $blLines[$_] -match $pat })
if ($hits.Count -ne 1) { Refuse "$($hits.Count) backlog lines match (need exactly 1)" }

# agent (tab, cwd)
$agent = $null
try {
    if ($AgentJson) {
        if (Test-Path -LiteralPath $AgentJson -PathType Leaf) { $raw = Get-Content -LiteralPath $AgentJson -Raw } else { $raw = $AgentJson }
    } else {
        $raw = (& herdr agent list | Out-String)
        if ($LASTEXITCODE -ne 0) { throw "exit $LASTEXITCODE" }
    }
    $agent = @(($raw | ConvertFrom-Json).result.agents) | Where-Object { $_ -and $_.name -eq "fm-$Slug" } | Select-Object -First 1
} catch { Refuse ('herdr unavailable: ' + $_.Exception.Message.Split("`n")[0]) }

# worktree: listed by git, not the main one, branch fm/<slug>
function Norm($p) { ([string]$p).Replace('/', '\').TrimEnd('\').ToLowerInvariant() }
$wt = $null; $first = $true; $cur = $null
foreach ($l in @(& git -C $Project worktree list --porcelain) + '') {
    if ($l -like 'worktree *') { $cur = @{ path = $l.Substring(9); branch = '' } }
    elseif ($l -like 'branch *' -and $cur) { $cur.branch = $l.Substring(7) }
    elseif ($l -eq '' -and $cur) {
        if (-not $first -and $cur.branch -eq "refs/heads/fm/$Slug") {
            if (-not $agent -or -not $agent.cwd -or (Norm $agent.cwd) -eq (Norm $cur.path) -or (Norm $cur.path).EndsWith("fm-$Slug".ToLowerInvariant())) { $wt = $cur.path }
        }
        $first = $false; $cur = $null
    }
}
if ($wt) {
    if (@(& git -C $wt status --porcelain).Count -gt 0) { Refuse "worktree $wt has uncommitted changes" }
}

$arch = Join-Path $fm "archive\$Slug"
$copies = @(@('briefs', 'brief'), @('reviews', 'review'), @('reports', 'report')) | Where-Object { Test-Path -LiteralPath (Join-Path $fm "$($_[0])\$Slug.md") }
$n = $copies.Count + $(if ($agent) { 1 } else { 0 })
if ($DryRun) {
    if ($agent) { Write-Output "1. save transcript of fm-$Slug -> $arch\transcript.txt" } else { Write-Output '1. (agent gone) no transcript' }
    Write-Output "2. copy $($copies.Count) files -> $arch ($(($copies | ForEach-Object { $_[1] }) -join ', '))"
    if ($agent) { Write-Output "3. herdr tab close $($agent.tab_id)" } else { Write-Output '3. (agent gone) no tab to close' }
    if ($wt) { Write-Output "4. git worktree remove $wt (branch fm/$Slug kept)" } else { Write-Output '4. no worktree to remove' }
    Write-Output "5. backlog line $($hits[0] + 1) -> [done (retired)] (backup backlog.md.bak)"
    Write-Output "6. print: retired $Slug`: $n files archived, $(if ($agent) { "tab closed" } else { "no tab" })$(if ($wt) { ', worktree removed' })"
    exit 0
}

# archive first; close the tab only after it succeeds
New-Item -ItemType Directory -Force -Path $arch | Out-Null
if ($agent) {
    $tx = Join-Path $arch 'transcript.txt'
    try {
        (& herdr agent read "fm-$Slug" --source recent-unwrapped --lines 300 | Out-String) | Out-File -LiteralPath $tx -Encoding utf8
        if ($LASTEXITCODE -ne 0) { throw "exit $LASTEXITCODE" }
    } catch { Refuse ('cannot save transcript: ' + $_.Exception.Message.Split("`n")[0]) }
    if ((Get-Item -LiteralPath $tx).Length -lt 8) { Refuse 'transcript is empty; tab left open' }
}
foreach ($c in $copies) { Copy-Item -LiteralPath (Join-Path $fm "$($c[0])\$Slug.md") -Destination (Join-Path $arch "$($c[1]).md") -Force }
if ($agent) { & herdr tab close $agent.tab_id | Out-Null; if ($LASTEXITCODE -ne 0) { Refuse "herdr tab close failed (archive kept in $arch)" } }
if ($wt) { & git -C $Project worktree remove $wt | Out-Null; if ($LASTEXITCODE -ne 0) { Refuse "git worktree remove failed for $wt (archive saved, tab closed)" } }
Copy-Item -LiteralPath $backlog -Destination "$backlog.bak" -Force
$blLines[$hits[0]] = $blLines[$hits[0]] -replace '^- \[[^\]]*\]', '- [done (retired)]'
[IO.File]::WriteAllLines($backlog, [string[]]$blLines, (New-Object Text.UTF8Encoding($false)))
Write-Output "retired $Slug`: $n files archived, $(if ($agent) { "tab closed" } else { "no tab" })$(if ($wt) { ', worktree removed' })"
