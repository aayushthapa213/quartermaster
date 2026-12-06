# Tests for qm-board.ps1. Scratch dir under TEMP only. Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-board.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$script = Join-Path (Split-Path -Parent $here) 'scripts\qm-board.ps1'
$root = Join-Path ([IO.Path]::GetTempPath()) ('qmboard-' + [guid]::NewGuid().ToString('N'))
$D = [string][char]0x2014; $S = " $D "
$enc = New-Object Text.UTF8Encoding $false
$fail = 0; $n = 0; $lastExit = 0
function Run([string[]]$a) {
    $o = & powershell -NoProfile -ExecutionPolicy Bypass -File $script @a
    $script:lastExit = $LASTEXITCODE
    return (@($o) -join "`n").Trim()
}
function Check($name, $ok) { $script:n++; if ($ok) { Write-Host "ok   $name" } else { $script:fail++; Write-Host "FAIL $name (exit $lastExit)" } }
function Proj($content) {
    $p = Join-Path $root ([guid]::NewGuid().ToString('N').Substring(0, 6))
    New-Item -ItemType Directory -Force (Join-Path $p '.firstmate') | Out-Null
    if ($null -ne $content) { [IO.File]::WriteAllText((Join-Path $p '.firstmate\backlog.md'), $content, $enc) }
    return $p
}
function Bl($p) { [IO.File]::ReadAllText((Join-Path $p '.firstmate\backlog.md'), $enc) }

# --- round trip on a copy of the real backlog (fallback: synthetic) ---
$real = 'C:\Users\Student\.claude\skills\quartermaster\.firstmate\backlog.md'
$orig = $null
foreach ($c in @($real, (Join-Path (Split-Path -Parent $here) '.firstmate\backlog.md'))) { if (Test-Path -LiteralPath $c) { $orig = [IO.File]::ReadAllText($c, $enc); break } }
if (-not $orig) { $orig = "# Backlog`n- [done] old-one${S}me${S}n1${S}n2`n- watch: cron x`n- [running] live-one${S}who${S}branch${S}note${S}report`n" }
$p = Proj $orig
$r = Run @('add', 'zz-new', '-Status', 'queued', '-Who', 'fm-zz/sonnet', '-Note', 'a note', '-Project', $p)
Check 'add prints one line' ($r -eq 'added zz-new: queued' -and $lastExit -eq 0)
$after = Bl $p
Check 'add appends, old bytes untouched' ($after.StartsWith($orig) -and $after.Substring($orig.Length).Trim() -eq "- [queued] zz-new${S}fm-zz/sonnet${S}a note")
$r = Run @('set', 'zz-new', 'running', '-Project', $p)
Check 'set prints one line' ($r -eq 'set zz-new: running' -and $lastExit -eq 0)
Check 'set wrote .bak (pre-set)' ((Test-Path "$p\.firstmate\backlog.md.bak") -and ([IO.File]::ReadAllText("$p\.firstmate\backlog.md.bak", $enc) -eq $after))
$set = Bl $p
Check 'set changed only the status' ($set -eq $after.Replace('[queued] zz-new', '[running] zz-new'))
$r = Run @('set', 'zz-new', 'done (retired)', '-Project', $p)
Check 'set done (retired)' ($r -eq 'set zz-new: done (retired)' -and (Bl $p).Contains("- [done (retired)] zz-new${S}fm-zz/sonnet${S}a note"))
$r = Run @('set', 'zz-new', 'done', '-Note', "x $D y", '-Who', 'me', '-Project', $p)
Check 'set -Note with em dash' ((Bl $p).Contains("- [done] zz-new${S}me${S}x $D y") -and -not (Bl $p).Contains([string][char]0xFFFD))
$final = Bl $p
Check 'untouched lines byte-identical' (($final.Substring(0, $orig.Length)) -eq $orig)
$sh = Run @('show', '-Project', $p)
$shl = @($sh -split "`n")
Check 'show: count line + <=15 lines' ($shl[0] -match '^\d+ tasks: ' -and $shl.Count -le 15)
Check 'show hides done rows' ($sh -notmatch '\[done')
# multi-dash note lines keep all parts
$p = Proj "- [running] a${S}w${S}n1${S}n2${S}n3`n"
$null = Run @('set', 'a', 'blocked-on-captain', '-Project', $p)
Check 'set keeps 5-part line' ((Bl $p) -eq "- [blocked-on-captain] a${S}w${S}n1${S}n2${S}n3`n")
# refusals
$p = Proj "# Backlog`n- [queued] a${S}w`n- [queued] a${S}w2`n- [queued] b${S}w`n"
$r = Run @('set', 'b', 'bogus', '-Project', $p); Check 'invalid status refused' ($r -like 'refused:*' -and $lastExit -eq 1)
$r = Run @('add', 'c', '-Status', 'bogus', '-Project', $p); Check 'invalid add status refused' ($r -like 'refused:*' -and $lastExit -eq 1)
$r = Run @('add', 'b', '-Status', 'queued', '-Project', $p); Check 'duplicate add refused' ($r -like 'refused:*' -and $lastExit -eq 1)
$r = Run @('set', 'nope', 'running', '-Project', $p); Check 'missing slug refused' ($r -like 'refused:*' -and $lastExit -eq 1)
$r = Run @('set', 'a', 'running', '-Project', $p); Check 'ambiguous slug refused' ($r -like 'refused:*' -and $lastExit -eq 1)
# CRLF and no trailing newline preserved
$p = Proj "# Backlog`r`n- [queued] a${S}w"
$null = Run @('set', 'a', 'running', '-Project', $p)
Check 'CRLF + no trailing newline kept' ((Bl $p) -eq "# Backlog`r`n- [running] a${S}w")
# add creates file; no BOM
$p = Proj $null
$null = Run @('add', 'x', '-Status', 'queued', '-Project', $p)
$bytes = [IO.File]::ReadAllBytes("$p\.firstmate\backlog.md")
Check 'add creates file with heading, no BOM' ((Bl $p) -eq "# Backlog`n- [queued] x`n" -and $bytes[0] -eq 0x23)
# show cap
$many = "# Backlog`n" + ((1..20 | ForEach-Object { "- [running] t$_${S}w`n" }) -join '') + "- [done] d1${S}w`n"
$p = Proj $many
$sh = Run @('show', '-Project', $p); $shl = @($sh -split "`n")
Check 'show caps at 15 with +N more' ($shl.Count -eq 15 -and $shl[-1] -eq '+7 more' -and $shl[0] -eq '21 tasks: 20 running, 1 done')
# mixed endings: every existing line keeps its own terminator
$mixed = "# Backlog`n- [queued] a${S}w`r`n- [done] b${S}w`n- [running] c${S}w`n"
$p = Proj $mixed
$null = Run @('add', 'z', '-Status', 'queued', '-Project', $p)
Check 'mixed: add keeps every original byte, new line takes last terminator (LF)' ((Bl $p) -ceq ($mixed + "- [queued] z`n"))
$p = Proj $mixed
$null = Run @('set', 'b', 'running', '-Project', $p)
Check 'mixed: set on LF line changes only that text' ((Bl $p) -ceq "# Backlog`n- [queued] a${S}w`r`n- [running] b${S}w`n- [running] c${S}w`n")
$p = Proj $mixed
$null = Run @('set', 'a', 'running', '-Project', $p)
Check 'mixed: set on CRLF line keeps CRLF' ((Bl $p) -ceq "# Backlog`n- [running] a${S}w`r`n- [done] b${S}w`n- [running] c${S}w`n")
# unterminated last line: add gives it the new ending and leaves the new line unterminated
$p = Proj "# Backlog`n- [queued] a${S}w"
$null = Run @('add', 'z', '-Status', 'queued', '-Project', $p)
Check 'LF, no trailing newline: old last line gets LF, new line unterminated' ((Bl $p) -ceq "# Backlog`n- [queued] a${S}w`n- [queued] z")
$p = Proj "# Backlog`r`n- [queued] a${S}w`r`n"
$null = Run @('add', 'z', '-Status', 'queued', '-Project', $p)
Check 'CRLF-only: new line is CRLF' ((Bl $p) -ceq "# Backlog`r`n- [queued] a${S}w`r`n- [queued] z`r`n")
$p = Proj "# Backlog`r`n- [queued] a${S}w"
$null = Run @('add', 'z', '-Status', 'queued', '-Project', $p)
Check 'CRLF, no trailing newline: old last line gets CRLF, new line unterminated' ((Bl $p) -ceq "# Backlog`r`n- [queued] a${S}w`r`n- [queued] z")
Remove-Item -Recurse -Force $root
Write-Host "$($n - $fail)/$n passed"
if ($fail) { exit 1 }
