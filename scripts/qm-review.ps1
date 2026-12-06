# qm-review.ps1 - the review gate's copying chores in one call each. The decision (which advice to accept) stays with the first mate.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/qm-review.ps1 start <slug> [<slug>...] [-Project <dir>]
#        ... fold <slug> -Agree <list|all|none> [-Note <text>] [-Project <dir>]     list = 1,2,4 or 1-7,9
#        ... close [-Force] [-Project <dir>]
# start: lints each brief (refuses on LINT lines), writes .firstmate/briefs/review-<first slug>.txt, dispatches fm-assistant, THEN sets each slug in-review.
#        Output: dispatched line, board line, limit/wait line (picked by prefix, never by position).
# fold:  copies the agreed numbered advice items verbatim into the brief's "## Assistant's advice", appends "## First mate" to the review, lints -Final.
#        Item = a line at column 0 starting `N. ` plus its continuation lines, up to a blank line, a "## " heading or the next item; items must be numbered 1..m.
#        -Agree none writes "None accepted; the first mate's reasons are in the review file." (no parentheses: lint drops whole-line (...) lines).
# close: saves the reviewer transcript to .firstmate/archive/reviewer-<yyyyMMdd-HHmm>.txt, closes its tab, drops its limits.json entry.
#        Refuses while it is working (unless -Force) or if the transcript is empty.
# -HerdrExe: herdr executable (tests point it at a fake shim). Files are UTF-8 no BOM; line endings of existing files are kept.
param([Parameter(Mandatory, Position = 0)][ValidateSet('start', 'fold', 'close')][string]$Command,
      [Parameter(Position = 1, ValueFromRemainingArguments)][string[]]$Slugs, [string]$Agree, [string]$Note,
      [string]$Project = '.', [switch]$Force, [string]$HerdrExe = 'herdr')
$ErrorActionPreference = 'Stop'
$utf8 = New-Object Text.UTF8Encoding($false)
$sd = Split-Path -Parent $MyInvocation.MyCommand.Path
function Refuse($m) { Write-Output "refused: $m"; exit 1 }
if (-not (Test-Path -LiteralPath $Project -PathType Container)) { Refuse "no such project dir $Project" }
$dir = (Resolve-Path -LiteralPath $Project).Path.TrimEnd('\')
$fm = Join-Path $dir '.firstmate'
function Sub($script, $a) { $ErrorActionPreference = 'Continue'; $o = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $sd $script) @a 2>$null | Out-String; $script:psrc = $LASTEXITCODE; return @($o -split "\r?\n" | Where-Object { $_.Trim() -ne '' }) }
function EolOf($t) { if ($t -match '^[^\n]*\r\n') { "`r`n" } else { "`n" } }
function Lines($t) { @([regex]::Split($t, '(?<=\n)') | Where-Object { $_ -ne '' }) }   # lines keep their terminators

if ($Command -eq 'start') {
    if (-not $Slugs -or $Slugs.Count -eq 0) { Refuse 'start needs at least one slug' }
    foreach ($s in $Slugs) { if ($s -cnotmatch '^[a-z0-9-]+$') { Refuse "slug '$s' must match [a-z0-9-]+" } }
    $lint = @()
    foreach ($s in $Slugs) { $o = Sub 'qm-lint-brief.ps1' @($s, '-Project', $dir); $lint += @($o | Where-Object { $_ -match '^LINT:' } | ForEach-Object { "$s`: $_" }) }
    if ($lint.Count) { $lint; exit 1 }
    $vis = Join-Path $dir 'VISION.md'
    $P = New-Object Collections.Generic.List[string]
    $P.Add('You are the Assistant: give the first review of the crew briefs below. Be blunt and short.')
    $P.Add("Read $fm\crew.md" + $(if (Test-Path -LiteralPath $vis) { " and $vis" }) + '.')
    $P.Add('Briefs to review:')
    foreach ($s in $Slugs) { $P.Add("- $fm\briefs\$s.md") }
    $P.Add('For each brief write ' + "$fm\reviews\<slug>.md" + ' (one file per brief). Its first line is exactly `VERDICT: go`, `VERDICT: change` or `VERDICT: stop` (one word), then numbered advice (1. 2. 3. ...), at most ~12 lines per brief.')
    $P.Add('Check each brief against VISION.md: a conflict means VERDICT: stop.')
    $P.Add('When every review file is written, reply REVIEW DONE and stop.')
    $pf = Join-Path $fm "briefs\review-$($Slugs[0]).txt"
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $pf) | Out-Null
    [IO.File]::WriteAllText($pf, (($P -join "`n") + "`n"), $utf8)
    $o = Sub 'qm-dispatch.ps1' @('assistant', '-Reviewer', '-PromptFile', $pf, '-Project', $dir, '-HerdrExe', $HerdrExe); $rc = $psrc
    $ref = @($o | Where-Object { $_ -match '^refused' } | Select-Object -First 1)
    $dsp = @($o | Where-Object { $_ -match '^dispatched' } | Select-Object -First 1)
    $lm = @($o | Where-Object { $_ -match '^limit:' } | Select-Object -First 1)
    if ($ref.Count) { $ref[0]; exit 1 }
    if ($rc -ne 0 -or -not $dsp.Count) { Write-Output ('refused: dispatch failed: ' + $(if ($o.Count) { $o[0] } else { "exit $rc" })); exit 1 }
    $warn = @($o | Where-Object { $_ -match 'WARN:' } | Select-Object -First 1)
    $badBoard = @()
    foreach ($s in $Slugs) {
        $null = Sub 'qm-board.ps1' @('set', $s, 'in-review', '-Project', $dir)
        if ($psrc -ne 0) { $null = Sub 'qm-board.ps1' @('add', $s, '-Status', 'in-review', '-Project', $dir) }
        if ($psrc -ne 0) { $badBoard += $s }
    }
    Write-Output ($dsp[0] + $(if ($warn.Count) { ' | WARN: not working after 20s, check the pane' }))
    Write-Output $(if ($badBoard.Count) { "board: NOT updated for $($badBoard -join ', ')" } else { "board: $($Slugs -join ', ') in-review" })
    if ($lm.Count) { Write-Output $lm[0] }
    exit 0
}

if ($Command -eq 'fold') {
    if (-not $Slugs -or $Slugs.Count -ne 1) { Refuse 'fold needs exactly one slug' }
    $slug = $Slugs[0]
    if ($slug -cnotmatch '^[a-z0-9-]+$') { Refuse "slug '$slug' must match [a-z0-9-]+" }
    if (-not $PSBoundParameters.ContainsKey('Agree') -or -not $Agree.Trim()) { Refuse 'fold needs -Agree <list|all|none>' }
    $bp = Join-Path $fm "briefs\$slug.md"; $rp = Join-Path $fm "reviews\$slug.md"
    if (-not (Test-Path -LiteralPath $bp)) { Refuse "no brief at $bp" }
    if (-not (Test-Path -LiteralPath $rp)) { Refuse "no review at $rp" }
    $rt = [IO.File]::ReadAllText($rp, $utf8)
    $rlines = @([regex]::Split($rt, '\r?\n'))
    if (@($rlines | Where-Object { $_ -match '^\s*VERDICT\s*:' }).Count -eq 0) { Refuse 'review has no VERDICT line' }
    # items: only `^\d+\.\s` at column 0 starts one; stop at a blank line, a "## " heading or the next item; nothing from an existing "## First mate" on
    $items = New-Object Collections.ArrayList; $cur = $null
    foreach ($l in $rlines) {
        if ($l -match '^##\s+First mate\b') { break }
        if ($l -match '^(\d+)\.\s') { $cur = @{ n = [int]$Matches[1]; lines = New-Object Collections.ArrayList }; [void]$cur.lines.Add($l); [void]$items.Add($cur) }
        elseif ($cur -and $l.Trim() -ne '' -and $l -notmatch '^##\s') { [void]$cur.lines.Add($l) }
        else { $cur = $null }
    }
    $m = $items.Count
    if ($m -eq 0) { Refuse 'review has no numbered advice items (expected lines like "1. ...")' }
    for ($i = 0; $i -lt $m; $i++) { if ($items[$i].n -ne $i + 1) { Refuse "advice items are not numbered 1..$m without gaps (found: $(($items | ForEach-Object { $_.n }) -join ','))" } }
    $ag = $Agree.Trim(); $pick = @()
    if ($ag -ieq 'all') { $pick = 1..$m }
    elseif ($ag -ieq 'none') { $pick = @() }
    else {
        foreach ($t in ($ag -split '\s*,\s*')) {
            if ($t -match '^(\d+)$') { $lo = [int]$Matches[1]; $hi = $lo }
            elseif ($t -match '^(\d+)\s*-\s*(\d+)$') { $lo = [int]$Matches[1]; $hi = [int]$Matches[2] }
            else { Refuse "-Agree '$t' is not a number or range (use 1,2,4 or 1-7,9 or all or none)" }
            if ($lo -gt $hi -or $lo -lt 1 -or $hi -gt $m) { Refuse "-Agree '$t' has no matching item (the review has items 1..$m)" }
            $pick += $lo..$hi
        }
        $pick = @($pick | Sort-Object -Unique)
    }
    $bt = [IO.File]::ReadAllText($bp, $utf8)
    $bl = @(Lines $bt)
    $h = -1
    for ($i = 0; $i -lt $bl.Count; $i++) { if ($bl[$i] -match "^##\s*Assistant.s advice") { $h = $i; break } }
    if ($h -lt 0) { Refuse "brief has no '## Assistant's advice' section" }
    $e = $h + 1; while ($e -lt $bl.Count -and $bl[$e] -notmatch '^##\s') { $e++ }
    $oldBody = (@($bl[($h + 1)..($e - 1)]) -join '').Trim()
    if ($e -eq $h + 1) { $oldBody = '' }
    if ($oldBody -ne '(filled after review)' -and $oldBody -notmatch '^<the agreed points from the review gate>$') { Refuse "brief's Assistant's advice is not the placeholder (already folded?)" }
    $eol = EolOf $bt
    $head = 'Agreed by the first mate; these override the Spec where they differ.'
    if ($ag -ieq 'all') { $head += " All $m accepted"; $fmLine = 'All accepted.' }
    elseif ($ag -ieq 'none') { $fmLine = 'None accepted.' }
    else { $head += " Accepted $($pick -join ',')"; $fmLine = "Accepted $ag." }
    if ($Note) { $head += $(if ($ag -ieq 'none') { " $Note" } else { "; $Note" }); $fmLine += " $Note" }
    if ($ag -ine 'none' -and $head -notmatch '[.!?]$') { $head += '.' }
    $new = New-Object Collections.ArrayList
    [void]$new.Add($head)
    if ($ag -ieq 'none') { [void]$new.Add("None accepted; the first mate's reasons are in the review file.") }
    foreach ($n in $pick) { foreach ($l in $items[$n - 1].lines) { [void]$new.Add($l) } }
    $out = New-Object Text.StringBuilder
    for ($i = 0; $i -le $h; $i++) { [void]$out.Append($bl[$i]) }
    if ($bl[$h] -notmatch '\n$') { [void]$out.Append($eol) }
    foreach ($l in $new) { [void]$out.Append($l).Append($eol) }
    for ($i = $e; $i -lt $bl.Count; $i++) { [void]$out.Append($bl[$i]) }
    [IO.File]::WriteAllText($bp, $out.ToString(), $utf8)
    $reol = EolOf $rt
    $add = $(if ($rt -match '\n$') { '' } else { $reol }) + $reol + '## First mate' + $reol + $fmLine + $reol
    [IO.File]::WriteAllText($rp, ($rt + $add), $utf8)
    $o = Sub 'qm-lint-brief.ps1' @($slug, '-Final', '-Project', $dir)
    if ($psrc -eq 0) { Write-Output "folded $($pick.Count) of $m points; lint ok"; exit 0 }
    @($o | Where-Object { $_ -match '^LINT:' }); exit 1
}

# close
function Hx { $ErrorActionPreference = 'Continue'; $o = & $HerdrExe @args 2>$null | Out-String; $script:hx = $LASTEXITCODE; return $o }
try { $list = Hx agent list; if ($hx -ne 0) { throw "exit $hx" }
    $ag = @(($list | ConvertFrom-Json).result.agents) | Where-Object { $_ -and $_.name -eq 'fm-assistant' } | Select-Object -First 1
} catch { Refuse ('herdr unavailable: ' + $_.Exception.Message.Split("`n")[0]) }
if (-not $ag) { Write-Output 'no reviewer running'; exit 0 }
$tab = [string]$ag.tab_id
if (-not $Force) {
    $g = Hx agent get fm-assistant
    if ($g -match '"agent_status"\s*:\s*"working"') { Refuse 'reviewer still working (use -Force to close anyway)' }
}
$tx = Hx agent read fm-assistant --source recent-unwrapped --lines 400
if ($hx -ne 0) { Refuse 'cannot save transcript; reviewer left open' }
if ($tx.Trim().Length -lt 8) { Refuse 'transcript is empty; reviewer left open' }
$arch = Join-Path $fm ("archive\reviewer-" + (Get-Date -Format 'yyyyMMdd-HHmm') + '.txt')
New-Item -ItemType Directory -Force -Path (Split-Path -Parent $arch) | Out-Null
[IO.File]::WriteAllText($arch, $tx, $utf8)
$null = Hx tab close $tab
if ($hx -ne 0) { Refuse "herdr tab close failed (transcript kept in $arch)" }
$lp = Join-Path $fm 'limits.json'
if (Test-Path -LiteralPath $lp) {   # same temp-file-then-move write as qm-dispatch (qm-watch -Loop writes this file too)
    try {
        $o = Get-Content -LiteralPath $lp -Raw -Encoding UTF8 | ConvertFrom-Json
        $h = [ordered]@{}; $had = $false
        foreach ($p in $o.PSObject.Properties) {
            if ($p.Name -eq 'fm-assistant') { $had = $true; continue }
            $x = @{}; foreach ($q in $p.Value.PSObject.Properties) { $x[$q.Name] = $q.Value }; $h[$p.Name] = $x
        }
        if ($had) { $tmp = "$lp.$PID.tmp"; [IO.File]::WriteAllText($tmp, ($h | ConvertTo-Json -Depth 4), $utf8); Move-Item -LiteralPath $tmp -Destination $lp -Force }
    } catch { }
}
Write-Output "reviewer closed (tab $tab)"
