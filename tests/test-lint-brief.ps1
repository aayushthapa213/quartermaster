# Tests for qm-lint-brief.ps1. Scratch dir under TEMP only. Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests/test-lint-brief.ps1
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$script = Join-Path (Split-Path -Parent $here) 'scripts\qm-lint-brief.ps1'
$root = Join-Path ([IO.Path]::GetTempPath()) ('qmlint-' + [guid]::NewGuid().ToString('N'))
$proj = Join-Path $root 'proj'
New-Item -ItemType Directory -Force "$proj\.firstmate\briefs" | Out-Null
Set-Content "$proj\.firstmate\crew.md" @('# Crew', '## Protected files', '- SKILL.md (approved)', '- guard/*.ps1', '- templates/crew.md', '', '## Decisions', '- x') -Encoding ASCII
$fail = 0; $n = 0; $lastExit = 0
function Run([string[]]$a) {
    $o = & powershell -NoProfile -ExecutionPolicy Bypass -File $script @a -Project $proj
    $script:lastExit = $LASTEXITCODE
    return (@($o) -join "`n").Trim()
}
function Check($name, $ok) { $script:n++; if ($ok) { Write-Host "ok   $name" } else { $script:fail++; Write-Host "FAIL $name (exit $lastExit)" } }
function Brief($slug, $spec, $dod, $adv, $rules, $ctx) {
    $t = "# Brief: $slug`n## Captain's intent`nVision: VISION.md`nMake it cheaper.`n"
    if ($null -ne $spec) { $t += "## Spec`n$spec`n" }
    $t += "## Context`n$ctx`n## Assistant's advice`n$adv`n## Definition of done`n$dod`n## Rules`n$rules`n"
    [IO.File]::WriteAllText("$proj\.firstmate\briefs\$slug.md", $t, (New-Object Text.UTF8Encoding $false))
}
$okRules = 'Never edit a protected file: SKILL.md, guard/*.ps1. No AI attribution. Do not merge, push, delete.'
$dod3 = "- one`n- two`n- three"

Brief 'clean' "Build x.`n### Sub`nDetails." $dod3 '(filled after review)' $okRules 'See merge-plan.md and fm/p2-dispatch-floor; force-push is not used.'
$r = Run @('clean'); Check 'clean brief -> ok' ($r -eq "ok`nreview: optional" -and $lastExit -eq 0)
Check 'rules naming SKILL.md/delete do not flag' ($r -notmatch 'RISK')
$r = Run @("$proj\.firstmate\briefs\clean.md"); Check 'path form works' ($r -eq "ok`nreview: optional")
Brief 'del' 'Please delete the old cache.' $dod3 'x' $okRules 'c'
$r = Run @('del'); Check 'delete -> RISK + needed' ($r -match "RISK: scope word 'delete'" -and $r -match 'review: needed$' -and $lastExit -eq 0)
Brief 'prot' 'Edit SKILL.md to add a line.' $dod3 'x' $okRules 'c'
$r = Run @('prot'); Check 'SKILL.md named -> RISK' ($r -match 'RISK: protected path SKILL.md' -and $r -match 'review: needed$')
Brief 'glob' 'Touch guard/vault.ps1 carefully.' $dod3 'x' $okRules 'c'
$r = Run @('glob'); Check 'glob guard/*.ps1 matches guard\vault.ps1' ($r -match 'RISK: protected path guard/\*\.ps1')
Brief 'vis' 'Update VISION.md text.' $dod3 'x' $okRules 'c'
$r = Run @('vis'); Check 'VISION.md in spec -> RISK' ($r -match 'RISK: protected path VISION.md')
Brief 'hyph' 'Read merge-plan.md and drop-in.' $dod3 'x' $okRules 'c'
$r = Run @('hyph'); Check 'hyphenated words are not scope words' ($r -eq "ok`nreview: optional")
Brief 'ctx' 'Build x.' $dod3 'x' $okRules 'Reports say merge and delete happened earlier.'
$r = Run @('ctx'); Check 'scope word in Context -> no RISK (authors keep actions in Spec)' ($r -eq "ok`nreview: optional")
Brief 'cap' 'Build x.' $dod3 'x' $okRules 'c'
$t2 = [IO.File]::ReadAllText("$proj\.firstmate\briefs\cap.md").Replace('Make it cheaper.', 'Delete the slow path and push it.')
[IO.File]::WriteAllText("$proj\.firstmate\briefs\cap.md", $t2, (New-Object Text.UTF8Encoding $false))
$r = Run @('cap'); Check 'delete only in Captain''s intent -> no RISK' ($r -eq "ok`nreview: optional")
Brief 'adv' 'Build x.' $dod3 'Reviewer: also edit SKILL.md and delete old.' $okRules 'c'
$r = Run @('adv'); Check 'SKILL.md only in Assistant''s advice -> no RISK' ($r -eq "ok`nreview: optional")
Brief 'specprot' 'Edit SKILL.md.' $dod3 'x' $okRules 'c'
$r = Run @('specprot'); Check 'Edit SKILL.md in Spec -> RISK' ($r -match 'RISK: protected path SKILL.md' -and $r -match 'review: needed$')
Brief 'dodprot' 'Build x.' "- one`n- SKILL.md updated" 'x' $okRules 'c'
$r = Run @('dodprot'); Check 'SKILL.md in Definition of done -> RISK' ($r -match 'RISK: protected path SKILL.md')
Brief 'oos2' "Build x.`nOut of scope: SKILL.md." $dod3 'x' $okRules 'c'
$r = Run @('oos2'); Check 'Out of scope: SKILL.md in Spec -> no RISK' ($r -eq "ok`nreview: optional")
Brief 'steps' 'Build x.' $dod3 'x' $okRules 'c'
$t3 = [IO.File]::ReadAllText("$proj\.firstmate\briefs\steps.md").Replace("## Context", "## Steps`nDelete the old cache.`n## Context")
[IO.File]::WriteAllText("$proj\.firstmate\briefs\steps.md", $t3, (New-Object Text.UTF8Encoding $false))
$r = Run @('steps'); Check 'delete under non-standard "## Steps" -> RISK' ($r -match "RISK: scope word 'delete'")
Brief 'semi' "Edit SKILL.md; do not touch guard." $dod3 'x' $okRules 'c'
$r = Run @('semi'); Check 'Edit SKILL.md; do not touch guard -> RISK (negation skips only its clause)' ($r -match 'RISK: protected path SKILL.md')
Brief 'comma' "Edit SKILL.md, do not touch guard." $dod3 'x' $okRules 'c'
$r = Run @('comma'); Check 'KNOWN GAP: comma-joined negation skips the whole clause -> no RISK' ($r -eq "ok`nreview: optional")
[IO.File]::WriteAllText("$proj\.firstmate\briefs\nohead.md", "Edit SKILL.md and delete the cache.`n", (New-Object Text.UTF8Encoding $false))
$r = Run @('nohead'); Check 'brief with no ## headings is still scanned -> RISK' ($r -match 'RISK: scope word ''delete''' -and $r -match 'RISK: protected path SKILL.md')
Brief 'dod8' 'Build x.' ((1..8 | ForEach-Object { "$_. item $_" }) -join "`n") 'x' $okRules 'c'
$r = Run @('dod8'); Check 'DoD with 8 items -> LINT, exit 1' ($r -match 'LINT: definition of done has 8 items \(max 6\)' -and $lastExit -eq 1)
Brief 'noapp' 'Build x.' $dod3 'x' 'Be nice. protected files stay.' 'c'
$r = Run @('noapp'); Check 'rules without attribution -> LINT' ($r -match "LINT: Rules do not mention 'AI attribution'" -and $lastExit -eq 1)
Brief 'oos' "Build x.`nOut of scope: SKILL.md, README.md." $dod3 'x' $okRules 'c'
$r = Run @('oos'); Check 'Out of scope: SKILL.md -> no RISK' ($r -eq "ok`nreview: optional")
Brief 'nev' "Build x.`nNever delete X." $dod3 'x' $okRules 'c'
$r = Run @('nev'); Check 'Never delete X -> no RISK' ($r -eq "ok`nreview: optional")
Brief 'del2' "Build x.`nDelete the old cache." $dod3 'x' $okRules 'c'
$r = Run @('del2'); Check 'Delete the old cache -> RISK' ($r -match "RISK: scope word 'delete'" -and $r -match 'review: needed$')
Brief 'bt' 'Flags words like `delete`, `merge` and `push` in the text.' $dod3 'x' $okRules 'c'
$r = Run @('bt'); Check 'words in backticks -> no RISK' ($r -eq "ok`nreview: optional")
Brief 'many' "delete a.`nremove b.`npublish c.`ndeploy d.`npush e.`nmerge f." $dod3 'x' $okRules 'c'
$r = Run @('many'); Check 'scope words capped at 3 + summary line' (@($r -split "`n" | Where-Object { $_ -like 'RISK: scope word*' }).Count -eq 4 -and $r -match 'RISK: scope words: deploy, push, merge \(lines \d+,\d+,\d+\)')
Brief 'nospec' $null $dod3 'x' $okRules 'c'
$r = Run @('nospec'); Check 'missing Spec -> LINT, exit 1' ($r -match "LINT: missing section '## Spec'" -and $lastExit -eq 1)
Brief 'emptyspec' '(fill me)' $dod3 'x' $okRules 'c'
$r = Run @('emptyspec'); Check 'placeholder Spec counts empty' ($r -match "LINT: section 'Spec' is empty" -and $lastExit -eq 1)
Brief 'noadv' 'Build x.' $dod3 '(filled after review)' $okRules 'c'
$r = Run @('noadv', '-Final'); Check '-Final with empty advice -> LINT' ($r -match "LINT: Assistant's advice is empty" -and $lastExit -eq 1)
$r = Run @('noadv'); Check 'without -Final empty advice ok' ($r -match '^ok' -and $lastExit -eq 0)
$r = Run @('nonexistent'); Check 'missing brief -> LINT, exit 1' ($r -match '^LINT: brief not found' -and $lastExit -eq 1)
Check 'output never names the skill' ((Run @('del')) + (Run @('nospec')) -notmatch '(?i)quartermaster')
Brief 'oosline' 'Out of scope: every other file. SKILL.md is protected.' $dod3 'x' $okRules 'c'
$r = Run @('oosline'); Check 'exact "Out of scope ... SKILL.md is protected." line in Spec -> no RISK' ($r -eq "ok`nreview: optional")
Brief 'oosdash' '- out of scope: README.md. Also guard/*.ps1.' $dod3 'x' $okRules 'c'
$r = Run @('oosdash'); Check 'dash "out of scope" line skipped whole -> no RISK' ($r -eq "ok`nreview: optional")
Brief 'protclause' 'SKILL.md is protected; edit README.md' $dod3 'x' $okRules 'c'
$r = Run @('protclause'); Check '"is protected" clause is negation -> no RISK for SKILL.md' ($r -notmatch 'RISK: protected path SKILL.md')
Brief 'protparen' 'Edit SKILL.md (protected, captain approved)' $dod3 'x' $okRules 'c'
$r = Run @('protparen'); Check 'Edit SKILL.md (protected, captain approved) -> RISK' ($r -match 'RISK: protected path SKILL.md' -and $r -match 'review: needed$')
Brief 'evenprot' 'Edit SKILL.md even though it is protected.' $dod3 'x' $okRules 'c'
$r = Run @('evenprot'); Check 'KNOWN GAP: "Edit SKILL.md even though it is protected" is one clause -> no RISK' ($r -eq "ok`nreview: optional")
# unfilled placeholders: the raw template from references/briefs.md (first fenced block)
$bt = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $here) 'references\briefs.md'))
$tpl = [regex]::Match($bt, '(?s)```\r?\n(.*?)\r?\n```').Groups[1].Value
[IO.File]::WriteAllText("$proj\.firstmate\briefs\raw.md", $tpl, (New-Object Text.UTF8Encoding $false))
$r = Run @('raw')
Check 'raw template -> LINT unfilled placeholder in intent, spec and done' ($r -match "LINT: unfilled placeholder in Captain's intent \(line 2\)" -and $r -match 'LINT: unfilled placeholder in Spec \(line 5\)' -and $r -match 'LINT: unfilled placeholder in Definition of done \(line \d+\)' -and $lastExit -eq 1)
Brief 'inline' 'Run qm-board.ps1 set <slug> <status> then <x> again.' "- run `qm-board.ps1 set <slug> <status>``n- two" 'x' $okRules 'c'
$r = Run @('inline'); Check 'inline <slug> examples are not placeholders' ($r -notmatch 'LINT' -and $lastExit -eq 0)
Brief 'bullet' "- <describe the work>`n  * <x>" $dod3 'x' $okRules 'c'
$r = Run @('bullet'); Check 'bulleted placeholder line -> LINT' ($r -match 'LINT: unfilled placeholder in Spec \(line 6\)' -and $lastExit -eq 1)
Brief 'fenced' "Quote:`n``````n<the captain's ask>`n``````n" $dod3 'x' $okRules '<only context>'
$r = Run @('fenced'); Check 'placeholder inside a fence, or in Context, is not flagged' ($r -notmatch 'LINT' -and $lastExit -eq 0)
Remove-Item -Recurse -Force $root
Write-Host "$($n - $fail)/$n passed"
if ($fail) { exit 1 }
