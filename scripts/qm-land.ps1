# qm-land.ps1 - verify and land a finished crewmate's branch fm/<slug> (the first mate's landing chores in one or two calls).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/qm-land.ps1 check <slug> [-Project <dir>] [-Base <branch>]
#        ... merge <slug> [-Project <dir>] [-Base <branch>] [-Push] [-DeleteBranch] [-AgentJson <json|file>]
# check: merges fm/<slug> into a temp detached worktree of <base> (default as qm-floor: origin/HEAD, main, master), runs the tests there
#   (tests/run-all.ps1, else the `Test command: <cmd>` line of .firstmate/crew.md via cmd /c, else `no tests`), runs qm-floor and checks
#   VISION.md is untouched. Prints at most 3 lines: `PASS tests (...); floor clean|<n> FLOOR; vision untouched` or `FAIL ...`; exit 0/1.
# merge: main checkout must be on <base>, clean (tracked files) and not mid-merge. Runs qm-retire -DryRun (every refusal check), then
#   git merge (ff-only, else a merge commit; conflict = abort and refuse), then the real qm-retire, then qm-handoff refresh.
#   Pushes only with -Push, deletes the branch only with -DeleteBranch (git branch -d). Never forces anything.
# -AgentJson: passed to qm-retire and qm-handoff (replaces `herdr agent list`; tests).
param([Parameter(Mandatory, Position = 0)][ValidateSet('check', 'merge')][string]$Action, [Parameter(Mandatory, Position = 1)][string]$Slug,
    [string]$Project = '.', [string]$Base = '', [switch]$Push, [switch]$DeleteBranch, [string]$AgentJson)
$ErrorActionPreference = 'Stop'
$dir = (Resolve-Path -LiteralPath $Project).Path
$br = "fm/$Slug"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
function Refuse($m) { Write-Output "refused $Slug`: $m"; exit 1 }
# git helper: stdout lines, exit code in $script:rc; stderr dropped (never 2>&1 under Stop)
function Gx { $ErrorActionPreference = 'Continue'; $o = & git -C $script:gdir @args 2>$null; $script:rc = $LASTEXITCODE; return @($o | ForEach-Object { "$_" }) }
function Probe { $o = Gx @args; if ($script:rc -eq 0) { return ($o -join '').Trim() }; return '' }
function Ps1 { $ErrorActionPreference = 'Continue'; $o = & powershell -NoProfile -ExecutionPolicy Bypass -File @args 2>$null; $script:rc = $LASTEXITCODE; return @($o | ForEach-Object { "$_".Trim() } | Where-Object { $_ }) }
$script:gdir = $dir
if ((Probe rev-parse --is-inside-work-tree) -ne 'true') { Refuse "$dir is not a git repository" }
if (-not $Base) {   # as qm-floor: origin/HEAD name if that local branch exists, else main, else master
    $oh = (Probe symbolic-ref --short refs/remotes/origin/HEAD) -replace '^origin/', ''
    foreach ($c in @($oh, 'main', 'master')) { if ($c -and (Probe rev-parse --verify --quiet "refs/heads/$c")) { $Base = $c; break } }
    if (-not $Base) { $Base = 'main' }
}
if (-not (Probe rev-parse --verify --quiet "refs/heads/$Base")) { Refuse "no base branch $Base" }
if (-not (Probe rev-parse --verify --quiet "refs/heads/$br")) { Refuse "no branch $br" }

if ($Action -eq 'check') {
    $tmp = Join-Path $env:TEMP ('qmland-' + [guid]::NewGuid().ToString('N').Substring(0, 12))
    $fails = New-Object System.Collections.Generic.List[string]
    $pass = ''
    try {
        $null = Gx worktree add --detach $tmp $Base
        if ($rc -ne 0) { Refuse "cannot create temp worktree for $Base" }
        $script:gdir = $tmp
        $null = Gx merge --no-commit --no-ff $br
        if ($rc -ne 0) { $fails.Add("FAIL merge conflict with $Base") }
        else {
            # tests
            $testNote = ''
            $ra = Join-Path $tmp 'tests\run-all.ps1'
            $cmd = ''
            $crew = Join-Path $dir '.firstmate\crew.md'
            if (Test-Path -LiteralPath $crew) { $tl = @(Get-Content -LiteralPath $crew -Encoding UTF8 | Where-Object { $_ -match '^\s*[-*]?\s*Test command:\s*\S' }); if ($tl.Count) { $cmd = ([regex]::Match($tl[0], 'Test command:\s*(.+?)\s*$')).Groups[1].Value.Trim('`') } }
            Push-Location -LiteralPath $tmp
            try {
                if (Test-Path -LiteralPath $ra) {
                    $o = @(Ps1 $ra); $trc = $rc
                    if ($trc -eq 0) { $testNote = 'tests (' + $(if ($o.Count) { $o[-1] } else { 'no output' }) + ')' }
                    else { $f = @($o | Where-Object { $_ -match '(?i)fail' } | Select-Object -First 2); if (-not $f) { $f = @($o | Select-Object -Last 1) }; $fails.Add("FAIL tests (exit $trc): " + ($f -join ' | ')) }
                } elseif ($cmd) {
                    $ErrorActionPreference = 'Continue'
                    $o = @(& cmd /c $cmd 2>$null | ForEach-Object { "$_".Trim() } | Where-Object { $_ }); $trc = $LASTEXITCODE
                    $ErrorActionPreference = 'Stop'
                    if ($trc -eq 0) { $testNote = 'tests (' + $(if ($o.Count) { $o[-1] } else { 'no output' }) + ')' }
                    else { $fails.Add("FAIL tests (exit $trc): " + $(if ($o.Count) { $o[-1] } else { 'no output' })) }
                } else { $testNote = 'no tests' }
            } finally { Pop-Location }
        }
        if (-not $fails.Count) {
            $script:gdir = $dir
            $fo = @(Ps1 (Join-Path $here 'qm-floor.ps1') $Slug -Project $dir -Base $Base); $frc = $rc
            $nf = @($fo | Where-Object { $_ -like 'FLOOR:*' }).Count
            $more = @($fo | Where-Object { $_ -match '^\+(\d+) more' })
            if ($more.Count) { $nf += [int]([regex]::Match($more[0], '\d+').Value) }
            if ($frc -ne 0) { $fails.Add('FAIL floor: ' + $(if ($fo.Count) { $fo[0] } else { 'qm-floor failed' })) }
            $vis = @(Gx diff --name-only "$Base...$br" -- VISION.md)
            if ($vis.Count -and $vis[0]) { $fails.Add("FAIL vision changed: VISION.md differs from $Base") }
            if (-not $fails.Count) { $pass = "PASS $testNote; floor $(if ($nf) { "$nf FLOOR" } else { 'clean' }); vision untouched" }
        }
    } finally {
        $script:gdir = $dir
        if ($tmp.StartsWith($env:TEMP, [StringComparison]::OrdinalIgnoreCase) -and (Split-Path -Leaf $tmp) -like 'qmland-*') {
            $null = Gx worktree remove --force $tmp
            if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
            $null = Gx worktree prune
        }
    }
    if ($fails.Count) { $fails | Select-Object -First 3 | ForEach-Object { Write-Output $_ }; exit 1 }
    Write-Output $pass; exit 0
}

# ---- merge
if ((Probe rev-parse --abbrev-ref HEAD) -ne $Base) { Refuse "main checkout is not on $Base" }
if (@(Gx status --porcelain --untracked-files=no | Where-Object { $_ }).Count) { Refuse 'main checkout has uncommitted changes' }
$null = Gx rev-parse -q --verify MERGE_HEAD
if ($rc -eq 0) { Refuse 'a merge is already in progress in the main checkout' }
$retire = Join-Path $here 'qm-retire.ps1'
$rt = Join-Path $env:TEMP ('qm-retire-' + [guid]::NewGuid().ToString('N').Substring(0, 12) + '.ps1')   # temp copy: retire may delete the folder it runs from
$aj = @(); if ($AgentJson) { $aj = @('-AgentJson', $AgentJson) }
try {
    Copy-Item -LiteralPath $retire -Destination $rt -Force
    $o = @(Ps1 $rt $Slug -Project $dir -DryRun @aj)
    if ($rc -ne 0) { Write-Output $(if ($o.Count) { $o[0] } else { "refused $Slug`: qm-retire -DryRun failed" }); exit 1 }

    $null = Gx merge --ff-only $br
    if ($rc -ne 0) {
        $null = Gx merge --no-edit -m "Merge $br" $br
        if ($rc -ne 0) { $null = Gx merge --abort; Refuse "merge conflict with $Base (nothing retired, nothing merged)" }
    }
    $sha = Probe rev-parse --short HEAD
    $line = "landed $Slug -> $Base $sha"
    $o = @(Ps1 $rt $Slug -Project $dir @aj)
    if ($rc -ne 0) { Write-Output ("$line; retire refused: " + $(if ($o.Count) { $o[0] } else { 'no output' })); exit 1 }
} finally { Remove-Item -LiteralPath $rt -Force -ErrorAction SilentlyContinue }

if (Test-Path -LiteralPath (Join-Path $dir '.firstmate\HANDOFF.md') -PathType Leaf) { $null = Ps1 (Join-Path $here 'qm-handoff.ps1') refresh -Project $dir @aj }
if ($Push) {
    $ErrorActionPreference = 'Continue'
    $po = @(& git -C $dir push origin $Base 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ })
    $prc = $LASTEXITCODE; $ErrorActionPreference = 'Stop'
    if ($prc -ne 0) { Write-Output "$line; push FAILED: $(if ($po.Count) { $po[0] } else { "exit $prc" })"; exit 1 }
    $line += ' pushed'
}
if ($DeleteBranch) {
    $null = Gx branch -d $br
    if ($rc -ne 0) { Write-Output "$line; branch delete refused (git branch -d $br)"; exit 1 }
    $line += ' branch deleted'
}
Write-Output $line
