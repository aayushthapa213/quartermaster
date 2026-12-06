# qm-dispatch.ps1 - review-gated dispatch of one crewmate in one call.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/qm-dispatch.ps1 <slug> -Tier haiku|sonnet|opus [-Project <dir>] [-Plain] [-DryRun]
#        ... [-Minutes <n>]  time limit (default haiku 20, sonnet 45, opus 60, reviewer 20; else a brief line `Time limit: <n> min`)
#        <slug> -Extend <n>  only rewrites the limit entry: limit = minutes elapsed now + n (no herdr call)
#        ... -Reviewer -PromptFile <path> [-Tier opus]   (slug is ignored: agent fm-assistant, tab fm:assistant, implies -Plain, no gate, no board)
# Gate: <dir>/.firstmate/briefs/<slug>.md + reviews/<slug>.md (first VERDICT line: go|change; stop refuses) + non-placeholder "## Assistant's advice".
# Workspace: git worktree fm/<slug> (default in a git repo) or a plain tab. Prompt = short pointer to the brief's absolute path
# (PS 5.1 native argv drops embedded quotes, so the brief text itself is never passed on the command line).
# Refuses with one line `refused <slug>: ...` (exit 1). After the workspace exists a failure never deletes anything; it names tab/pane.
# -HerdrExe: herdr executable (tests point it at a fake shim).
param([Parameter(Mandatory)][string]$Slug, [ValidateSet('haiku', 'sonnet', 'opus')][string]$Tier, [string]$Project = '.',
    [switch]$Plain, [int]$Minutes, [int]$Extend, [switch]$Reviewer, [string]$PromptFile, [switch]$DryRun, [string]$HerdrExe = 'herdr')
$ErrorActionPreference = 'Stop'
$utf8 = New-Object Text.UTF8Encoding($false)
function LoadLimits($path) {   # ordered name -> hashtable; missing or corrupt file = empty
    $h = [ordered]@{}
    if (Test-Path -LiteralPath $path) {
        try { $o = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $o.PSObject.Properties) { $e = @{}; foreach ($q in $p.Value.PSObject.Properties) { $e[$q.Name] = $q.Value }; $h[$p.Name] = $e }
        } catch { $h = [ordered]@{} }
    }
    return $h
}
function SaveLimits($path, $h) {   # temp file then move: watch and dispatch may run together
    New-Item -ItemType Directory -Force (Split-Path -Parent $path) | Out-Null
    $tmp = "$path.$PID.tmp"; [IO.File]::WriteAllText($tmp, ($h | ConvertTo-Json -Depth 4), $utf8); Move-Item -LiteralPath $tmp -Destination $path -Force
}
$limPath = Join-Path (Join-Path (Resolve-Path -LiteralPath $Project).Path '.firstmate') 'limits.json'
if ($PSBoundParameters.ContainsKey('Extend')) {   # returns before the tier check, the gate and every herdr call
    $lim = LoadLimits $limPath
    if ($Extend -lt 1) { Write-Output "refused $Slug`: -Extend needs minutes >= 1"; exit 1 }
    if (-not $lim.Contains("fm-$Slug")) { Write-Output "refused $Slug`: no limit entry for fm-$Slug"; exit 1 }
    $e = $lim["fm-$Slug"]
    $el = [int]([DateTime]::UtcNow - [DateTime]::Parse([string]$e.started_utc, [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind').ToUniversalTime()).TotalMinutes
    $e['limit_min'] = $el + $Extend; $e.Remove('checkpoint_utc'); SaveLimits $limPath $lim
    Write-Output "extended fm-$Slug`: limit $($e['limit_min']) min ($el elapsed + $Extend)"; exit 0
}
if ($Reviewer) { $Slug = 'assistant'; $Plain = $true; if (-not $PSBoundParameters.ContainsKey('Tier')) { $Tier = 'opus' } }
function Refuse($m) { Write-Output "refused $Slug`: $m"; exit 1 }
if (-not $Tier) { Refuse 'need -Tier haiku|sonnet|opus' }
$name = "fm-$Slug"
$dir = (Resolve-Path -LiteralPath $Project).Path
$fm = Join-Path $dir '.firstmate'
$brief = Join-Path $fm "briefs\$Slug.md"

# 1. gate
if ($Reviewer) {
    if (-not $PromptFile -or -not (Test-Path -LiteralPath $PromptFile -PathType Leaf)) { Refuse '-Reviewer needs an existing -PromptFile' }
    $target = (Resolve-Path -LiteralPath $PromptFile).Path
} else {
    $target = $brief
    $review = Join-Path $fm "reviews\$Slug.md"
    if (-not (Test-Path -LiteralPath $brief)) { Refuse "no brief at $brief" }
    if (-not (Test-Path -LiteralPath $review)) { Refuse "no review at $review (nothing starts without review)" }
    $vl = @(Get-Content -LiteralPath $review -Encoding UTF8 | Where-Object { $_ -match '^\s*VERDICT\s*:' })   # only the FIRST VERDICT line counts
    $vm = if ($vl.Count) { [regex]::Match([string]$vl[0], '^\s*VERDICT\s*:\s*(\S+)(.*)$') } else { $null }
    if (-not $vm -or $vm.Groups[1].Value -notmatch '^(?i)(go|change|stop)$' -or $vm.Groups[2].Value -match '^\s*[|/]') { Refuse 'review has no single VERDICT' }
    if ($vm.Groups[1].Value -ieq 'stop') { Refuse 'review says stop' }
    $txt = Get-Content -LiteralPath $brief -Raw -Encoding UTF8
    $m = [regex]::Match($txt, "(?ms)^##\s*Assistant.s advice[^\r\n]*\r?\n(.*?)(?=^##\s|\z)")
    $adv = $m.Groups[1].Value.Trim()
    if (-not $m.Success -or $adv -eq '' -or $adv -match '^\(filled after review\)$') { Refuse "brief's Assistant's advice is empty or still the placeholder" }
}
if ($PSBoundParameters.ContainsKey('Minutes')) { if ($Minutes -lt 1) { Refuse '-Minutes must be >= 1' }; $limit = $Minutes }
elseif ($txt -and $txt -match '(?im)^\s*[-*]?\s*Time limit:\s*(\d+)\s*min') { $limit = [int]$Matches[1] }
elseif ($Reviewer) { $limit = 20 }
else { $limit = @{ haiku = 20; sonnet = 45; opus = 60 }[$Tier] }
$isGit = (-not $Plain) -and (Test-Path -LiteralPath (Join-Path $dir '.git'))
$prompt = "Read your brief at $target and follow it. The project's shared state is $fm\ (absolute path; do not use a relative .firstmate)."
$cmds = @()
if ($isGit) { $cmds += "$HerdrExe worktree create --cwd `"$dir`" --branch fm/$Slug --label `"fm:$Slug`" --no-focus --trust-repository" }
else { $cmds += "$HerdrExe tab create --workspace <HERDR_WORKSPACE_ID> --cwd `"$dir`" --label `"fm:$Slug`" --no-focus" }
$cmds += "$HerdrExe agent start $name --kind claude --pane <pane> -- --permission-mode auto --model $Tier"
$cmds += "(if the pane shows a folder-trust dialog: $HerdrExe agent send-keys $name <key> <key>)"
$cmds += "$HerdrExe agent prompt $name `"$prompt`""
$cmds += "poll $HerdrExe agent get $name until working (~20s)"
if (-not $Reviewer) { $cmds += "qm-board.ps1 set $Slug running -Who $name/$Tier -Project `"$dir`"" }
if ($DryRun) { $i = 0; foreach ($c in $cmds) { $i++; Write-Output "$i. $c" }; exit 0 }

# 2. no duplicate agent
function Hx { $ErrorActionPreference = "Continue"; $o = & $HerdrExe @args 2>$null | Out-String; $script:hx = $LASTEXITCODE; return $o }
function Pid1($raw, $key) { $r = [regex]::Match($raw, '"' + $key + '"\s*:\s*"([^"]+)"'); if ($r.Success) { $r.Groups[1].Value } else { '' } }
try { $list = Hx agent list; if ($hx -ne 0) { throw "exit $hx" }
    $dup = @(($list | ConvertFrom-Json).result.agents) | Where-Object { $_ -and $_.name -eq $name }
} catch { Refuse ('herdr unavailable: ' + $_.Exception.Message.Split("`n")[0]) }
if ($dup) { Refuse "agent $name already exists" }

# 3. workspace
if (-not $isGit -and -not $env:HERDR_WORKSPACE_ID) { Refuse 'plain mode needs HERDR_WORKSPACE_ID (run inside herdr)' }
if ($isGit) { $raw = Hx worktree create --cwd $dir --branch "fm/$Slug" --label "fm:$Slug" --no-focus --trust-repository }
else { $raw = Hx tab create --workspace $env:HERDR_WORKSPACE_ID --cwd $dir --label "fm:$Slug" --no-focus }
if ($hx -ne 0) { Refuse ("workspace create failed: " + $raw.Trim().Split("`n")[0]) }
$pane = $null; $tab = ''; $wtPath = ''
try { $j = $raw | ConvertFrom-Json; $pane = $j.result.root_pane.pane_id; $tab = $j.result.tab.tab_id; $wtPath = $j.result.worktree.path } catch { }
if (-not $pane) { $pane = Pid1 $raw 'pane_id' }
if (-not $tab) { $tab = Pid1 $raw 'tab_id' }
if (-not $pane) { Refuse 'no pane_id in herdr output' }
$where = "tab $tab pane $pane" + $(if ($wtPath) { " worktree $wtPath" })
function Fail($m) { Refuse "$m - left in place: $where (qm-retire it)" }

# 4. start the agent; a new folder blocks startup on the trust dialog (cursor on "No, exit": `down enter` = "Yes, I trust")
$dd = '--'; $null = Hx agent start $name --kind claude --pane $pane $dd --permission-mode auto --model $Tier
if ($hx -ne 0) {
    $ready = $false
    for ($t = 0; $t -lt 6; $t++) {
        if ((Hx agent read $name --source recent-unwrapped --lines 40) -match '(?i)one you trust|trust this folder|do you trust') { $null = Hx agent send-keys $name down enter; break }
        Start-Sleep -Milliseconds 700
    }
    for ($t = 0; $t -lt 15 -and -not $ready; $t++) { if ((Hx agent get $name) -match '"interactive_ready"\s*:\s*true') { $ready = $true } else { Start-Sleep -Seconds 1 } }
    if (-not $ready) { Fail 'agent start failed or never became ready' }
}

# 5. prompt (short pointer, no --wait)
$null = Hx agent prompt $name $prompt
if ($hx -ne 0) { Fail 'agent prompt failed' }

$lim = LoadLimits $limPath   # written only now: never on -DryRun or a refusal
$lim[$name] = @{ limit_min = $limit; started_utc = [DateTime]::UtcNow.ToString('o') }
try { SaveLimits $limPath $lim } catch { }

# 6. confirm working
$working = $false
for ($t = 0; $t -lt 20 -and -not $working; $t++) {
    $g = Hx agent get $name
    if ($g -match '"agent_status"\s*:\s*"working"') { $working = $true } else { Start-Sleep -Seconds 1 }
}

# 7. board
$board = 'board: n/a (reviewer)'
if (-not $Reviewer) {
    $board = 'board: not updated'
    $bs = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'qm-board.ps1'
    if (Test-Path -LiteralPath $bs) {
        try {
            $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $bs set $Slug running -Who "$name/$Tier" -Project $dir | Out-String
            if ($LASTEXITCODE -ne 0) { $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $bs add $Slug -Status running -Who "$name/$Tier" -Project $dir | Out-String }
            if ($LASTEXITCODE -eq 0) { $board = "board: $Slug running" }
        } catch { }
    }
}
Write-Output "dispatched $name ($Tier) tab $tab pane $pane"
$tail = $(if ($wtPath) { "worktree $wtPath branch fm/$Slug" } elseif ($isGit) { "branch fm/$Slug" } else { "cwd $dir (no worktree)" })
if (-not $working) { $tail += ' | WARN: not working after 20s, check the pane' }
Write-Output $tail
Write-Output $board
Write-Output "limit: $limit min; wait: herdr agent wait $name --until done --timeout $([long]$limit * 60000)"
# 8. handoff refresh (last line, so a prefix parse of the lines above still works)
if (Test-Path -LiteralPath (Join-Path $fm 'HANDOFF.md') -PathType Leaf) {
    $hl = 'handoff: not refreshed'
    $hs = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'qm-handoff.ps1'
    try {
        $ErrorActionPreference = 'Continue'
        $ho = @(& powershell -NoProfile -ExecutionPolicy Bypass -File $hs refresh -Project $dir 2>$null | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
        if ($LASTEXITCODE -eq 0 -and $ho.Count) { $hl = $ho[-1] }
    } catch { }
    Write-Output $hl
}
