# qm-brief.ps1 - write a new crew brief from the standard template in one call.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/qm-brief.ps1 new <slug> [-Coding] [-Minutes <n>] [-Project <dir>]
# Writes <dir>/.firstmate/briefs/<slug>.md (LF, UTF-8 no BOM); refuses if it exists or the slug is not [a-z0-9-]+. Output: "created <path>".
# Captain's intent, Spec, Definition of done and Context get a whole-line <placeholder>; qm-lint-brief flags the first three
# (it does NOT check Context) until they are filled. "## Assistant's advice" is "(filled after review)" until qm-review.ps1 fold.
# Rules: the standard list with the absolute report path; -Coding pastes the lines between the coding-rules markers in references/briefs.md.
param([Parameter(Mandatory, Position = 0)][ValidateSet('new')][string]$Command, [Parameter(Mandatory, Position = 1)][string]$Slug,
      [switch]$Coding, [int]$Minutes, [string]$Project = '.')
$ErrorActionPreference = 'Stop'
function Refuse($m) { Write-Output "refused $Slug`: $m"; exit 1 }
if ($Slug -cnotmatch '^[a-z0-9-]+$') { Refuse 'slug must match [a-z0-9-]+' }
if ($PSBoundParameters.ContainsKey('Minutes') -and $Minutes -lt 1) { Refuse '-Minutes must be >= 1' }
if (-not (Test-Path -LiteralPath $Project -PathType Container)) { Refuse "no such project dir $Project" }
$dir = (Resolve-Path -LiteralPath $Project).Path.TrimEnd('\')
$path = Join-Path $dir ".firstmate\briefs\$Slug.md"
if (Test-Path -LiteralPath $path) { Refuse "brief exists: $path" }
$utf8 = New-Object Text.UTF8Encoding($false)

$crules = @()
if ($Coding) {
    $ref = Join-Path (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)) 'references\briefs.md'
    $m = [regex]::Match([IO.File]::ReadAllText($ref, $utf8), '(?s)<!-- coding-rules:start -->\r?\n(.*?)<!-- coding-rules:end -->')
    if (-not $m.Success) { Refuse "coding-rules markers not found in $ref" }
    $crules = @([regex]::Split($m.Groups[1].Value, '\r?\n') | Where-Object { $_ -ne '' -and $_ -notmatch '^\s*```' })   # drop the fence lines
    if ($crules.Count -eq 0) { Refuse "coding-rules block in $ref is empty" }
}

$L = New-Object Collections.Generic.List[string]
$L.AddRange([string[]]@(
    "## Captain's intent",
    "<the captain's ask in their words, plus any boundary they set; don't widen it>",
    'Vision: VISION.md (read it if the task touches goals). Brief conflicts with VISION.md = stop.',
    '## Spec',
    '<exactly what to build or find; what is out of scope>',
    '## Context',
    '<paths, prior decisions, relevant facts you already established; link .firstmate/crew.md>',
    "## Assistant's advice",
    '(filled after review)',
    '## Definition of done',
    '<concrete checks: tests pass, file exists at X, renders, report answers Q>'))
if ($PSBoundParameters.ContainsKey('Minutes')) { $L.Add("Time limit: $Minutes min") }
$L.AddRange([string[]]@(
    '## Rules',
    '- Do not merge, push, publish, or delete anything outside your worktree/scratch.',
    '- Never edit, move or delete a protected file (listed in .firstmate/crew.md).',
    '- Never touch .firstmate/guard/ (the guard and its unlock file).',
    '- Commits, PRs and files carry no AI attribution (no Co-Authored-By trailer, no Generated-with line).',
    "- Report to the first mate (whoever briefed you); shared state is in $dir\.firstmate\ (absolute path given in your prompt)."))
if ($Coding) { $L.AddRange([string[]]$crules) }
$L.AddRange([string[]]@(
    '- Do not ask the captain; if blocked on a real decision, stop and return',
    '  BLOCKED: <the decision, options, your recommendation>.',
    '- End with: STATUS (done|blocked|failed), what changed (paths/branch),',
    "  how you verified it, `"Skipped / risk`" in 1-2 lines. Write it to $dir\.firstmate\reports\$Slug.md too."))

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path) | Out-Null
[IO.File]::WriteAllText($path, (($L -join "`n") + "`n"), $utf8)
Write-Output "created $path"
