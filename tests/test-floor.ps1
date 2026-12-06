# Tests for qm-floor.ps1 on scratch git repos under $env:TEMP.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-floor.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$script = Join-Path (Split-Path -Parent $here) 'scripts\qm-floor.ps1'
$root = Join-Path ([IO.Path]::GetTempPath()) ('qmfloor-' + [guid]::NewGuid().ToString('N'))
$utf8 = New-Object Text.UTF8Encoding($false)
$fail = 0; $n = 0
function W($p, $t) { New-Item -ItemType Directory -Force (Split-Path -Parent $p) | Out-Null; [IO.File]::WriteAllText($p, $t, $utf8) }
function G($d) { $o = & git -C $d -c user.name=t -c user.email=t@t -c core.autocrlf=false @args 2>$null; if ($LASTEXITCODE -ne 0) { throw "git $args failed" } }
function Check($name, $ok, $info) { $script:n++; if ($ok) { Write-Host "ok   $name" } else { $script:fail++; Write-Host "FAIL $name : $info" } }
function Run($slug, $proj) { $o = & powershell -NoProfile -ExecutionPolicy Bypass -File $script $slug -Project $proj; $script:rc = $LASTEXITCODE; return (@($o) -join "`n").Trim() }
function NewRepo() {
    $d = Join-Path $root ([guid]::NewGuid().ToString('N').Substring(0, 6)); New-Item -ItemType Directory -Force $d | Out-Null
    G $d init -q -b main
    W "$d\SKILL.md" "skill`n"; W "$d\src\app.ps1" "ok`n"; W "$d\tests\app.test.js" "it('a', () => {})`n"; W "$d\.firstmate\crew.md" "## Protected files`n- SKILL.md`n- guard/*.ps1`n`n## Decisions`n"
    G $d add -A; G $d commit -qm base
    return $d
}

# dirty branch
$d = NewRepo
G $d checkout -q -b fm/x
W "$d\src\app.js" "it.skip('x', () => {})`nfoo // @ts-ignore`ntry { a() } catch {}`n"
W "$d\guard\g.ps1" "x`n"
W "$d\SKILL.md" "skill changed`n"
G $d rm -q tests/app.test.js
G $d add -A; G $d commit -qm work
$r = Run 'x' $d
Check 'dirty: it.skip with line' ($r -match 'FLOOR: src/app\.js:1 test skipped') $r
Check 'dirty: suppression line 2' ($r -match 'FLOOR: src/app\.js:2 suppression') $r
Check 'dirty: empty catch line 3' ($r -match 'FLOOR: src/app\.js:3 empty catch') $r
Check 'dirty: deleted test' ($r -match 'FLOOR: tests/app\.test\.js:0 test file deleted') $r
Check 'dirty: SKILL.md protected' ($r -match 'FLOOR: SKILL\.md:0 protected file touched') $r
Check 'dirty: glob guard/*.ps1 protected' ($r -match 'FLOOR: guard/g\.ps1:0 protected file touched') $r
Check 'dirty: last line needed, exit 0, no clean' ($r -match '(?m)review: needed$' -and $r -notmatch '(?m)^clean$' -and $rc -eq 0) "rc=$rc"

# brief paths: named file ok, others flagged
W "$d\.firstmate\briefs\x.md" "Edit ``src/app.js`` only. Also scripts/none.ps1 is mentioned. Temp in C:\Users\x\AppData\Local\Temp\a\b.txt`n"
$r = Run 'x' $d
Check 'brief: unnamed file flagged' ($r -match 'FLOOR: SKILL\.md not named in the brief' -and $r -match 'FLOOR: guard/g\.ps1 not named in the brief') $r
Check 'brief: named file not flagged' ($r -notmatch 'src/app\.js not named') $r
W "$d\.firstmate\briefs\x.md" "No paths here, just prose.`n"
$r = Run 'x' $d; Check 'brief: no named paths -> check skipped' ($r -notmatch 'not named in the brief') $r

# max 20 then +N more
G $d checkout -q -b fm/many main
$sb = New-Object Text.StringBuilder; 1..25 | ForEach-Object { [void]$sb.Append("// eslint-disable-line`n") }
W "$d\many.js" $sb.ToString(); G $d add -A; G $d commit -qm many
$r = Run 'many' $d
Check 'cap: 20 lines then +5 more' (@($r -split "`n" | Where-Object { $_ -like 'FLOOR:*' }).Count -eq 20 -and $r -match '(?m)^\+5 more$') $r


# bare filenames in the brief
G $d checkout -q -b fm/bare main
W "$d\README.md" "r`n"; W "$d\scripts\qm-floor.ps1" "x`n"; G $d add -A; G $d commit -qm bare
W "$d\.firstmate\briefs\bare.md" "Update README.md and qm-floor.ps1 please. Uses PS 5.1 on github.com.`n"
$r = Run 'bare' $d
Check 'bare: README.md named (root) -> no FLOOR' ($r -eq "clean`nreview: optional") $r
G $d checkout -q -b fm/bare2 main
W "$d\docs\other.md" "o`n"; G $d add -A; G $d commit -qm bare2
W "$d\.firstmate\briefs\bare2.md" "Update README.md only.`n"
$r = Run 'bare2' $d
Check 'bare: README.md named, docs/other.md changed -> flagged' ($r -match 'FLOOR: docs/other\.md not named in the brief') $r
W "$d\.firstmate\briefs\bare2.md" "Version PS 5.1, see v1.2 on github.com and github.com/DietrichGebert/ponytail for notes.`n"
$r = Run 'bare2' $d; Check 'bare: 5.1 / v1.2 / github.com not files -> check skipped' ($r -notmatch 'not named in the brief') $r
W "$d\.firstmate\briefs\bare2.md" "No paths here, e.g. Node.js and `$x.Count and `$m.Value work.`n"
$r = Run 'bare2' $d; Check 'bare: e.g. Node.js $x.Count prose -> check skipped' ($r -notmatch 'not named in the brief') $r
G $d checkout -q -b fm/bare3 main
W "$d\README.md" "r2`n"; G $d add -A; G $d commit -qm bare3
W "$d\.firstmate\briefs\bare3.md" "Edit ``src/app.ps1``.`nOut of scope: README.md`n"
$r = Run 'bare3' $d; Check 'bare: Out of scope README.md + README.md change -> flagged' ($r -match 'FLOOR: README\.md not named in the brief') $r

# clean branch
G $d checkout -q -b fm/ok main
W "$d\src\new.ps1" "Write-Output 'fine'`n"; G $d add -A; G $d commit -qm fine
$r = Run 'ok' $d
Check 'clean: clean + review optional' ($r -eq "clean`nreview: optional" -and $rc -eq 0) "[$r] rc=$rc"

# default base: only branch is master; and one with a main
$d = NewRepo; G $d branch -m main master
G $d checkout -q -b fm/m; W "$d\src\n.js" "it.skip('x', () => {})`n"; G $d add -A; G $d commit -qm w
$r = Run 'm' $d; Check 'default base: master-only repo works' ($rc -eq 0 -and $r -match 'FLOOR: src/n\.js:1 test skipped') "[$r] rc=$rc"
$d = NewRepo; G $d checkout -q -b fm/m; W "$d\src\n.js" "it.skip('x', () => {})`n"; G $d add -A; G $d commit -qm w
$r = Run 'm' $d; Check 'default base: main repo (no origin) works' ($rc -eq 0 -and $r -match 'FLOOR: src/n\.js:1 test skipped') "[$r] rc=$rc"
$d = NewRepo; G $d branch trunk; G $d update-ref refs/remotes/origin/trunk main; G $d symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk
G $d checkout -q -b fm/m; W "$d\src\n.js" "it.skip('x', () => {})`n"; G $d add -A; G $d commit -qm w
$r = Run 'm' $d; Check 'default base: origin/HEAD names local branch trunk -> used' ($rc -eq 0 -and $r -match 'FLOOR: src/n\.js:1') "[$r] rc=$rc"

# git failure
$r = Run 'nosuch' $d
Check 'git failure: one line, exit 1' ($rc -eq 1 -and @($r -split "`n").Count -eq 1 -and $r -like 'floor nosuch: git failed*') "[$r] rc=$rc"

Remove-Item -Recurse -Force $root -ErrorAction SilentlyContinue
Write-Host "$($n - $fail)/$n passed"
if ($fail) { exit 1 }
