# Tests for qm-brief.ps1 (temp projects only).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-brief.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$skill = Split-Path -Parent $here
$script = Join-Path $skill 'scripts\qm-brief.ps1'
$lint = Join-Path $skill 'scripts\qm-lint-brief.ps1'
$root = Join-Path ([IO.Path]::GetTempPath()) ('qmbrief-' + [guid]::NewGuid().ToString('N'))
$utf8 = New-Object Text.UTF8Encoding($false)
New-Item -ItemType Directory -Force $root | Out-Null
$fail = 0; $n = 0
function Check($name, $ok, $info) { $script:n++; if ($ok) { Write-Host "ok   $name" } else { $script:fail++; Write-Host "FAIL $name : $info" } }
function Run($a) { $o = & powershell -NoProfile -ExecutionPolicy Bypass -File $script @a 2>$null; $script:rc = $LASTEXITCODE; (@($o) -join "`n").Trim() }
function Lint($p, $slug) { $o = & powershell -NoProfile -ExecutionPolicy Bypass -File $lint $slug -Project $p 2>$null; $script:lrc = $LASTEXITCODE; @($o) }
function Proj() { $p = Join-Path $root ('p ' + [guid]::NewGuid().ToString('N').Substring(0, 5)); New-Item -ItemType Directory -Force $p | Out-Null; $p }

$p = Proj
$r = Run @('new', 'a1', '-Project', $p)
$f = Join-Path $p '.firstmate\briefs\a1.md'
Check 'created line' ($r -eq "created $f" -and $rc -eq 0 -and (Test-Path -LiteralPath $f)) "[$r] rc=$rc"
$txt = [IO.File]::ReadAllText($f, $utf8)
Check 'LF endings, no BOM' ($txt -notmatch "`r" -and $txt[0] -eq '#' -or $txt.StartsWith('## Captain')) 'eol/bom'
$l = Lint $p 'a1'
$ph = @($l | Where-Object { $_ -match '^LINT:' })
Check 'fresh brief: exactly 3 placeholder LINT lines' ($ph.Count -eq 3 -and @($ph | Where-Object { $_ -match 'unfilled placeholder in (Captain.s intent|Spec|Definition of done)' }).Count -eq 3 -and $lrc -eq 1) ($l -join ' | ')
Check 'Context placeholder present but NOT linted' ($txt -match '(?m)^<paths, prior decisions' -and -not ($ph -match 'Context')) 'context'
Check 'Vision line kept' ($txt -match '(?m)^Vision: VISION\.md \(read it') 'vision'
Check 'advice placeholder is the dispatch placeholder' ($txt -match "(?ms)## Assistant's advice\n\(filled after review\)\n## Definition of done") 'advice'
Check 'rules: absolute project dir and report path' ($txt.Contains("shared state is in $p\.firstmate\ (absolute") -and $txt.Contains("Write it to $p\.firstmate\reports\a1.md too.") -and $txt -notmatch '<project>' -and $txt -notmatch '(?m)^- <coding') $txt
Check 'no Time limit line by default, no coding block' ($txt -notmatch 'Time limit' -and $txt -notmatch 'Scope: before editing') 'defaults'
$filled = $txt -replace '(?m)^<the captain.s ask[^\r\n]*', 'Build the thing.' -replace '(?m)^<exactly what[^\r\n]*', 'Do X only.' -replace '(?m)^<concrete checks[^\r\n]*', '- file exists'
[IO.File]::WriteAllText($f, $filled, $utf8)
$l = Lint $p 'a1'
Check 'filled brief lints ok' ($lrc -eq 0 -and $l[0] -eq 'ok') ($l -join ' | ')

$r = Run @('new', 'a1', '-Project', $p); Check 'refuses existing brief' ($rc -eq 1 -and $r -like 'refused a1: brief exists*' -and [IO.File]::ReadAllText($f, $utf8) -eq $filled) "[$r] rc=$rc"
foreach ($bad in 'A1', 'a_1', 'a b', '../x', 'a.b') {
    $r = Run @('new', $bad, '-Project', $p); Check "refuses bad slug [$bad]" ($rc -eq 1 -and $r -like 'refused*slug*') "[$r] rc=$rc"
}
Check 'bad slug wrote nothing' (@(Get-ChildItem (Join-Path $p '.firstmate\briefs')).Count -eq 1) 'files'
$r = Run @('new', 'x', '-Project', (Join-Path $root 'nope')); Check 'refuses missing project dir' ($rc -eq 1 -and $r -like 'refused x:*') "[$r] rc=$rc"
$r = Run @('new', 'x', '-Minutes', '0', '-Project', $p); Check 'refuses -Minutes 0' ($rc -eq 1) "[$r] rc=$rc"

# -Minutes and -Coding (block must equal the text between the markers in references/briefs.md, fence lines dropped)
$r = Run @('new', 'm1', '-Minutes', '90', '-Coding', '-Project', $p)
$t2 = [IO.File]::ReadAllText((Join-Path $p '.firstmate\briefs\m1.md'), $utf8)
Check 'Time limit line' ($t2 -match '(?m)^Time limit: 90 min$') $t2
$ref = [IO.File]::ReadAllText((Join-Path $skill 'references\briefs.md'), $utf8)
$mm = [regex]::Match($ref, '(?s)<!-- coding-rules:start -->\r?\n(.*?)<!-- coding-rules:end -->')
Check 'markers exist outside the fence' ($mm.Success -and $mm.Groups[1].Value -match '^\s*```' -and $mm.Groups[1].Value.TrimEnd() -match '```$') 'markers'
$expect = (@([regex]::Split($mm.Groups[1].Value, '\r?\n') | Where-Object { $_ -ne '' -and $_ -notmatch '^\s*```' }) -join "`n")
Check 'coding block equals the markers text' ($expect.Length -gt 200 -and $t2.Contains($expect + "`n- Do not ask the captain")) 'block'
Check 'coding block sits in Rules, no fence lines in brief' ($t2.IndexOf('- Scope: before editing') -gt $t2.IndexOf('## Rules') -and $t2 -notmatch '```') 'rules/fence'
$l = Lint $p 'm1'; Check 'coding brief: same 3 placeholder LINT lines only' (@($l | Where-Object { $_ -match '^LINT:' }).Count -eq 3) ($l -join ' | ')

Remove-Item -Recurse -Force $root
Write-Host "$($n - $fail)/$n passed"
if ($fail) { exit 1 }
