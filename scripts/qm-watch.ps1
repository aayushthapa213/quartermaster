# qm-watch.ps1 - cheap 20-minute watch (run by a cron job). Prints "OK" (exit 0) or one line per problem (exit 1).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File scripts/qm-watch.ps1 -Project <dir>
# -AgentJson: JSON string or file path replacing `herdr agent list` (for tests).
param([string]$Project = '.', [string]$AgentJson, [int]$WorkingMinutes = 40)
$ErrorActionPreference = 'Stop'
$lines = New-Object System.Collections.Generic.List[string]
$info = New-Object System.Collections.Generic.List[string]
$fmDir = Join-Path $Project '.firstmate'
$now = [DateTime]::UtcNow

# (a) herdr agents
$raw = $null
try {
    if ($AgentJson) {
        if (Test-Path -LiteralPath $AgentJson -PathType Leaf) { $raw = Get-Content -LiteralPath $AgentJson -Raw } else { $raw = $AgentJson }
    } else {
        $raw = (& herdr agent list | Out-String)
        if ($LASTEXITCODE -ne 0) { throw "exit $LASTEXITCODE" }
    }
    $agents = @((($raw | ConvertFrom-Json).result.agents)) | Where-Object { $_ -and $_.name -like 'fm-*' }
} catch {
    $agents = $null
    $lines.Add('herdr unavailable or returned bad output: ' + $_.Exception.Message.Split("`n")[0])
}

if ($null -ne $agents) {
    $statePath = Join-Path $fmDir 'watch-state.json'
    $seen = @{}
    if (Test-Path -LiteralPath $statePath) {
        try {
            $st = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
            foreach ($p in $st.PSObject.Properties) { $seen[$p.Name] = [DateTime]::Parse([string]$p.Value, $null, 'RoundtripKind').ToUniversalTime() }
        } catch { $seen = @{} }   # corrupt state: start over
    }
    $next = [ordered]@{}
    # per-crewmate time limits (written by qm-dispatch): prune gone agents (only here, never when herdr failed)
    $limPath = Join-Path $fmDir 'limits.json'
    $lim = [ordered]@{}; $limDirty = $false
    if (Test-Path -LiteralPath $limPath) {
        try { $o = Get-Content -LiteralPath $limPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $o.PSObject.Properties) { $e = @{}; foreach ($q in $p.Value.PSObject.Properties) { $e[$q.Name] = $q.Value }; $lim[$p.Name] = $e }
        } catch { $lim = [ordered]@{} }
    }
    $names = @($agents | ForEach-Object { $_.name })
    foreach ($k in @($lim.Keys)) { if ($names -notcontains $k) { $lim.Remove($k); $limDirty = $true } }
    foreach ($a in $agents) {
        $over = $false
        if ($lim.Contains($a.name) -and $a.agent_status -in 'working','blocked') {
            $e = $lim[$a.name]
            $em = [int]($now - [DateTime]::Parse([string]$e.started_utc, [Globalization.CultureInfo]::InvariantCulture, 'RoundtripKind').ToUniversalTime()).TotalMinutes
            if ($em -gt [int]$e.limit_min) {
                $over = $true
                $sent = $(if ($e.ContainsKey('checkpoint_utc')) { ' (checkpoint sent)' } else { '' })
                $lines.Add("over time: $($a.name) $em/$($e.limit_min) min -> checkpoint$sent")
                if (-not $sent) { $e['checkpoint_utc'] = $now.ToString('o'); $limDirty = $true }
            }
        }
        if ($a.agent_status -eq 'blocked' -and -not $over) { $lines.Add("$($a.name) is blocked") }
        if ($a.agent_status -in 'idle','done') {   # (d) finished and reported: should be retired
            $slug = $a.name.Substring(3)
            $rep = Join-Path $fmDir "reports\$slug.md"
            if ((Test-Path -LiteralPath $rep) -and @(Get-Content -LiteralPath $rep | Where-Object { $_ -match '^\W*STATUS\W*:?\W*done\W*$' }).Count -gt 0) { $lines.Add("retire me: $slug") }
        }
        if ($a.agent_status -eq 'working') {
            $since = $now
            if ($seen.ContainsKey($a.name)) { $since = $seen[$a.name] }
            $next[$a.name] = $since.ToString('o')
            $mins = [int]($now - $since).TotalMinutes
            if ($mins -gt $WorkingMinutes -and -not $over -and -not $lim.Contains($a.name)) { $lines.Add("$($a.name) has been working for $mins min") }
        }
    }
    try {
        if (-not (Test-Path -LiteralPath $fmDir)) { New-Item -ItemType Directory -Path $fmDir | Out-Null }
        ($next | ConvertTo-Json) | Out-File -LiteralPath $statePath -Encoding utf8
    } catch { $lines.Add('cannot write watch-state.json: ' + $_.Exception.Message) }
    if ($limDirty) {
        try { $tmp = "$limPath.$PID.tmp"; [IO.File]::WriteAllText($tmp, ($lim | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding($false))); Move-Item -LiteralPath $tmp -Destination $limPath -Force }
        catch { $lines.Add('cannot write limits.json: ' + $_.Exception.Message) }
    }
}

# (b) guard vault check
$vault = Join-Path $fmDir 'guard\vault.ps1'
if (Test-Path -LiteralPath $vault) {
    try {
        # unlock.txt = the first mate is editing a protected file with the captain's OK: report only, never restore over the edit
        $unlocked = Test-Path -LiteralPath (Join-Path $fmDir 'guard\unlock.txt')
        $restore = @(); if (-not $unlocked) { $restore = @('-Restore') }
        $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $vault check @restore 2>&1 | ForEach-Object { "$_".Trim() } | Where-Object { $_ -and $_ -ne 'OK' }
        foreach ($l in $out) {
            if ($unlocked) { $l += ' (restore skipped: unlocked)' }
            if ($l -match '\(unlocked:') { $info.Add($l) } else { $lines.Add($l) }
        }
    } catch { $lines.Add('vault check failed: ' + $_.Exception.Message) }
}

# (c) unlock.txt
$unlock = Join-Path $fmDir 'guard\unlock.txt'
if (Test-Path -LiteralPath $unlock) {
    $age = [int]($now - (Get-Item -LiteralPath $unlock).LastWriteTimeUtc).TotalMinutes
    $body = (Get-Content -LiteralPath $unlock -TotalCount 3) -join ' | '
    $lines.Add("unlock.txt present (age $age min): $body")
}

$all = @($lines) + @($info)
if ($lines.Count -eq 0 -and $info.Count -eq 0) { Write-Output 'OK'; exit 0 }
$all | Select-Object -First 10 | ForEach-Object { Write-Output $_ }
if ($lines.Count -gt 0) { exit 1 }
exit 0
