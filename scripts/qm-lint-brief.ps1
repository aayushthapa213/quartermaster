# qm-lint-brief.ps1 - cheap structural + risk check of a crew brief before it goes to review.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/qm-lint-brief.ps1 <slug or path> [-Project <dir>] [-Final]
# Output: "LINT: ..." lines (exit 1), "RISK: ..." lines (no failure), then "review: needed|optional". Clean brief prints "ok".
# -Final also requires a non-empty Assistant's advice section.
param([Parameter(Mandatory, Position = 0)][string]$Brief, [string]$Project = '.', [switch]$Final)
$ErrorActionPreference = 'Stop'
$enc = New-Object Text.UTF8Encoding $false
$path = $Brief
if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { $path = Join-Path $Project ".firstmate\briefs\$Brief.md" }
if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Write-Output "LINT: brief not found: $Brief"; Write-Output 'review: needed'; exit 1 }
$lines = [regex]::Split([IO.File]::ReadAllText($path, $enc), "\r?\n")

# sections: heading key -> body lines; a section ends at the next "## " (### stays inside)
$want = [ordered]@{ "Captain's intent" = "captain.s intent"; 'Spec' = 'spec'; 'Context' = 'context'; "Assistant's advice" = "assistant.s advice"; 'Definition of done' = 'definition of done'; 'Rules' = 'rules' }
$body = @{}; $start = @{}; $cur = $null
for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^##\s+(?!#)(.*)$') {
        $cur = $null
        foreach ($k in $want.Keys) { if (-not $body.ContainsKey($k) -and $lines[$i] -imatch ('^##\s+' + $want[$k] + '\b')) { $cur = $k; $body[$k] = New-Object Collections.ArrayList; $start[$k] = $i } }
    } elseif ($cur) { [void]$body[$cur].Add($lines[$i]) }
}
function Content($k) { @($body[$k] | Where-Object { $_.Trim() -ne '' -and $_ -notmatch '^\s*\(.*\)\s*$' }) }
$out = @(); $risk = @()
foreach ($k in $want.Keys) { if (-not $body.ContainsKey($k)) { $out += "LINT: missing section '## $k'" } }
foreach ($k in 'Captain''s intent', 'Spec', 'Definition of done') { if ($body.ContainsKey($k) -and (Content $k).Count -eq 0) { $out += "LINT: section '$k' is empty" } }
if ($Final -and $body.ContainsKey("Assistant's advice") -and (Content "Assistant's advice").Count -eq 0) { $out += "LINT: Assistant's advice is empty (-Final)" }
if ($body.ContainsKey('Definition of done')) {
    $n = @($body['Definition of done'] | Where-Object { $_ -match '^\s*(?:[-*]|\d+[.)])\s+\S' }).Count
    if ($n -gt 6) { $out += "LINT: definition of done has $n items (max 6)" }
}
if ($body.ContainsKey('Rules')) {
    $r = $body['Rules'] -join "`n"
    if ($r -notmatch '(?i)protected') { $out += "LINT: Rules do not mention 'protected'" }
    if ($r -notmatch '(?i)AI attribution|Co-Authored-By') { $out += "LINT: Rules do not mention 'AI attribution'" }
}

# risk scan text = everything except the Rules section and the template's "Vision: VISION.md" line
$scan = New-Object Collections.ArrayList
for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($start.ContainsKey('Rules') -and $i -ge $start['Rules'] -and $i -le ($start['Rules'] + $body['Rules'].Count)) { continue }
    if ($lines[$i] -imatch 'Vision:\s*VISION\.md') { continue }
    if ($lines[$i] -imatch "out of scope|never|do not|don't|not touch|read only|read-only|nothing else") { continue }
    [void]$scan.Add(@(($i + 1), $lines[$i], ($lines[$i] -replace '`[^`]*`', ' ')))
}
$prot = @('VISION.md')
$crew = Join-Path $Project '.firstmate\crew.md'
if (Test-Path -LiteralPath $crew) {
    $in = $false
    foreach ($l in [regex]::Split([IO.File]::ReadAllText($crew, $enc), "\r?\n")) {
        if ($l -match '^##\s+Protected files') { $in = $true; continue }
        if ($in -and $l -match '^##\s') { break }
        if ($in -and $l -match '^\s*[-*]\s+(\S+)') { $prot += $Matches[1] }
    }
}
foreach ($p in ($prot | Select-Object -Unique)) {
    $bs = [string][char]92
    $cls = '[/' + $bs + $bs + ']'
    $glob = '[^/' + $bs + $bs + 's]*'
    $rx = '(?i)(?<![\w.-])' + ([regex]::Escape($p.Replace($bs, '/')).Replace('/', $cls).Replace($bs + '*', $glob)) + '(?![\w-])'
    $hit = $scan | Where-Object { $_[1] -match $rx } | Select-Object -First 1
    if ($hit) { $risk += "RISK: protected path $p named (line $($hit[0]))" }
}
$sw = @()
foreach ($w in 'delete', 'remove', 'publish', 'deploy', 'push', 'merge', 'release', 'migrate', 'drop', 'force') {
    $hit = $scan | Where-Object { $_[2] -match "(?i)(?<![\w-])$w(?![\w-])" } | Select-Object -First 1
    if ($hit) { $sw += , @($w, $hit[0]) }
}
foreach ($x in @($sw | Select-Object -First 3)) { $risk += "RISK: scope word '$($x[0])' (line $($x[1]))" }
if ($sw.Count -gt 3) {
    $rest = @($sw | Select-Object -Skip 3)
    $risk += "RISK: scope words: $(($rest | ForEach-Object { $_[0] }) -join ', ') (lines $(($rest | ForEach-Object { $_[1] }) -join ','))"
}
if ($out.Count -eq 0 -and $risk.Count -eq 0) { Write-Output 'ok' }
$out; $risk
Write-Output $(if ($risk.Count) { 'review: needed' } else { 'review: optional' })
if ($out.Count) { exit 1 }
