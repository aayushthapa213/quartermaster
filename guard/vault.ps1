<#
firstmate vault: dated backups and SHA-256 checksums of protected files.

  vault.ps1 snapshot [paths...]   Back up protected files and record their checksums. A file whose
                                  content differs from its last checksum is refused unless it is
                                  unlocked (.firstmate/guard/unlock.txt) or this is its first snapshot,
                                  so a snapshot can't quietly accept a tampered file.
  vault.ps1 check [-Restore]      Compare every protected file with its last checksum. With -Restore,
                                  put back the vaulted copy of any changed or missing file (the changed
                                  version is kept in the vault as *.tampered-<time>). Unlocked files are
                                  reported, not restored. Also flags entries removed from crew.md.
                                  Exit code 1 if anything needs the captain.
  vault.ps1 list                  Show protected files and their last vaulted checksum.

Run it with -File (powershell -NoProfile -ExecutionPolicy Bypass -File .firstmate/guard/vault.ps1 check),
not inside -Command, or the guard will treat the call as an inline script.
Layout: .firstmate/vault/<yyyy-MM-dd>/<path>, .firstmate/vault/checksums.txt (tab-separated:
time, sha256, path, vault copy), .firstmate/vault/protected-list.txt.
#>
param(
    [Parameter(Position = 0)][ValidateSet('snapshot', 'check', 'list')][string]$Action = 'check',
    [Parameter(Position = 1, ValueFromRemainingArguments = $true)][string[]]$Paths,
    [switch]$Restore,
    [string]$Root
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$root = Get-FmRoot $Root
if ($Root) { $root = [IO.Path]::GetFullPath($Root) }
$vault = Join-Path $root '.firstmate\vault'
$sums = Join-Path $vault 'checksums.txt'
$listFile = Join-Path $vault 'protected-list.txt'
New-Item -ItemType Directory -Force $vault | Out-Null

function Get-Hash([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower() }

function Get-Last {
    # path(lowercase) -> @{ Hash; Copy; Path }
    $last = @{}
    if (Test-Path -LiteralPath $sums) {
        foreach ($l in [IO.File]::ReadAllLines($sums)) {
            $f = $l -split "`t"
            if ($f.Count -ge 4) { $last[$f[2].ToLower()] = @{ Hash = $f[1]; Path = $f[2]; Copy = $f[3] } }
        }
    }
    return $last
}

function Save-Copy([string]$rel, [string]$suffix) {
    $src = Join-Path $root $rel
    $dir = Join-Path $vault (Get-Date -Format 'yyyy-MM-dd')
    $dest = Join-Path $dir ($rel + $suffix)
    if (Test-Path -LiteralPath $dest) {
        if (-not $suffix -and (Get-Hash $dest) -eq (Get-Hash $src)) { return $dest }
        $dest = Join-Path $dir ($rel + $suffix + '.' + (Get-Date -Format 'HHmmss'))
    }
    New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
    Copy-Item -LiteralPath $src -Destination $dest -Force
    return $dest
}

function ConvertTo-VaultRel([string]$p) { $p.Substring($vault.Length + 1) }

$protected = @(Get-FmProtectedFiles $root)
$unlocked = @(Get-FmUnlocked $root)
function Test-Unlocked([string]$rel) { foreach ($u in $unlocked) { if (Test-FmMatch $rel $u) { return $true } }; return $false }

switch ($Action) {

'snapshot' {
    $targets = $protected
    if ($Paths) {
        $targets = @()
        foreach ($p in $Paths) {
            $rel = ConvertTo-FmRel $root $p
            if (-not $rel) { Write-Warning "outside the project: $p"; continue }
            $targets += $rel
        }
    }
    $last = Get-Last
    $refused = 0
    foreach ($rel in $targets) {
        $src = Join-Path $root $rel
        if (-not (Test-Path -LiteralPath $src -PathType Leaf)) { Write-Warning "missing, not vaulted: $rel"; continue }
        $h = Get-Hash $src
        $prev = $last[$rel.ToLower()]
        if ($prev -and $prev.Hash -eq $h) { Write-Output "unchanged  $rel"; continue }
        if ($prev -and -not (Test-Unlocked $rel)) {
            Write-Output "REFUSED    $rel  (changed since its last snapshot and not unlocked; run check)"
            $refused++; continue
        }
        $copy = Save-Copy $rel ''
        Add-Content -LiteralPath $sums -Encoding UTF8 -Value ((Get-Date -Format 's') + "`t$h`t$rel`t" + (ConvertTo-VaultRel $copy))
        Write-Output ("vaulted    $rel  ->  " + (ConvertTo-VaultRel $copy))
    }
    if (-not $Paths) {
        Set-Content -LiteralPath $listFile -Encoding UTF8 -Value (@(Get-FmProtected $root) -join "`r`n")
    }
    if ($refused) { exit 1 }
}

'check' {
    $last = Get-Last
    $problems = 0
    foreach ($rel in $protected) {
        $src = Join-Path $root $rel
        $prev = $last[$rel.ToLower()]
        $exists = Test-Path -LiteralPath $src -PathType Leaf
        if (-not $prev) {
            if ($exists) { Write-Output "NEW        $rel  (never vaulted: run snapshot)" }
            else { Write-Output "MISSING    $rel  (listed in crew.md, never existed in the vault)" }
            $problems++; continue
        }
        if ($exists -and (Get-Hash $src) -eq $prev.Hash) { continue }
        $state = if ($exists) { 'CHANGED' } else { 'MISSING' }
        if (Test-Unlocked $rel) { Write-Output "$state    $rel  (unlocked: change in progress; snapshot when done)"; continue }
        $problems++
        if ($Restore) {
            if ($exists) { $kept = Save-Copy $rel ('.tampered-' + (Get-Date -Format 'HHmmss')) }
            $from = Join-Path $vault $prev.Copy
            New-Item -ItemType Directory -Force (Split-Path $src) | Out-Null
            Copy-Item -LiteralPath $from -Destination $src -Force
            $msg = "RESTORED   $rel  ($state; from $($prev.Copy)"
            if ($exists) { $msg += "; changed version kept at $(ConvertTo-VaultRel $kept)" }
            Write-Output ($msg + ')')
        } else {
            Write-Output "$state    $rel  (differs from vault copy $($prev.Copy); rerun with -Restore)"
        }
    }
    # Entries dropped from crew.md since the last full snapshot (a way to switch the guard off).
    if (Test-Path -LiteralPath $listFile) {
        $now = @(Get-FmProtected $root | ForEach-Object { $_.ToLower() })
        foreach ($old in [IO.File]::ReadAllLines($listFile)) {
            if ($old -and ($now -notcontains $old.ToLower())) {
                Write-Output "DROPPED    $old  (was in crew.md's protected list at the last snapshot)"
                $problems++
            }
        }
    }
    $u = Join-Path $root '.firstmate\guard\unlock.txt'
    if ($unlocked.Count) { Write-Output ("UNLOCKED   " + ($unlocked -join ', ') + "  (unlock.txt written " + (Get-Item -LiteralPath $u).LastWriteTime.ToString('s') + ")") }
    if ($problems) { exit 1 }
    Write-Output "ok         $($protected.Count) protected files match the vault"
}

'list' {
    $last = Get-Last
    foreach ($rel in $protected) {
        $prev = $last[$rel.ToLower()]
        if ($prev) { Write-Output ("{0}  {1}  {2}" -f $prev.Hash.Substring(0, 12), $rel, $prev.Copy) }
        else { Write-Output ("{0}  {1}" -f '(not vaulted)', $rel) }
    }
}
}
