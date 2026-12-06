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
    foreach ($a in $agents) {
        if ($a.agent_status -eq 'blocked') { $lines.Add("$($a.name) is blocked") }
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
            if ($mins -gt $WorkingMinutes) { $lines.Add("$($a.name) has been working for $mins min") }
        }
    }
    try {
        if (-not (Test-Path -LiteralPath $fmDir)) { New-Item -ItemType Directory -Path $fmDir | Out-Null }
        ($next | ConvertTo-Json) | Out-File -LiteralPath $statePath -Encoding utf8
    } catch { $lines.Add('cannot write watch-state.json: ' + $_.Exception.Message) }
}

# (b) guard vault check
$vault = Join-Path $fmDir 'guard\vault.ps1'
if (Test-Path -LiteralPath $vault) {
    try {
        $out = & powershell -NoProfile -ExecutionPolicy Bypass -File $vault check -Restore 2>&1 | ForEach-Object { "$_".Trim() } | Where-Object { $_ -and $_ -ne 'OK' }
        foreach ($l in $out) { if ($l -match '\(unlocked:') { $info.Add($l) } else { $lines.Add($l) } }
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
