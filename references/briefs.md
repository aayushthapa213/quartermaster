Read when writing a brief or when a crewmate's report format matters.

# Brief and report templates

Write each brief to `.firstmate/briefs/<slug>.md`. Every brief is self-contained: the crewmate sees nothing else.
Briefs say "the first mate" and ".firstmate/", and never name this skill or its short form: that would load the skill inside the crewmate.

```
## Captain's intent
<the captain's ask in their words, plus any boundary they set; don't widen it>
Vision: VISION.md (read it if the task touches goals). Brief conflicts with VISION.md = stop.
## Spec
<exactly what to build or find; what is out of scope>
## Context
<paths, prior decisions, relevant facts you already established; link .firstmate/crew.md>
## Assistant's advice
<the agreed points from the review gate>
## Definition of done
<concrete checks: tests pass, file exists at X, renders, report answers Q>
Time limit: <n> min (optional; default by tier: haiku 20, sonnet 45, opus 60)
## Rules
- Do not merge, push, publish, or delete anything outside your worktree/scratch.
- Never edit, move or delete a protected file (listed in .firstmate/crew.md).
- Never touch .firstmate/guard/ (the guard and its unlock file).
- Commits, PRs and files carry no AI attribution (no Co-Authored-By trailer, no Generated-with line).
- Report to the first mate (whoever briefed you); shared state is in <project>/.firstmate/ (absolute path given in your prompt).
- <coding task: paste the "Coding tasks only" rules here; else delete this line>
- Do not ask the captain; if blocked on a real decision, stop and return
  BLOCKED: <the decision, options, your recommendation>.
- End with: STATUS (done|blocked|failed), what changed (paths/branch),
  how you verified it, "Skipped / risk" in 1-2 lines. Write it to <project>/.firstmate/reports/<slug>.md too.
```

The guard scans whole command text, so write briefs that quote dangerous commands with the Write tool, not a shell heredoc.

## Checks (first mate runs these)
Run from the first mate's shell; `<skill>` is the skill folder, `<dir>` the project.
- Create a brief: `powershell -NoProfile -ExecutionPolicy Bypass -File <skill>/scripts/qm-brief.ps1 new <slug> [-Coding] [-Minutes <n>] -Project <dir>`.
  Run the review gate: `... qm-review.ps1 start <slug>... | fold <slug> -Agree <list|all|none> [-Note <text>] | close -Project <dir>`.
- Before the review gate: `powershell -NoProfile -ExecutionPolicy Bypass -File <skill>/scripts/qm-lint-brief.ps1 <slug> -Project <dir>`.
  Fix every `LINT:` line. `RISK:` lines go to the reviewer. A clean brief prints `ok`.
- Before dispatch: the same command with `-Final` added (also requires a filled Assistant's advice).
- After a ship crewmate commits: `powershell -NoProfile -ExecutionPolicy Bypass -File <skill>/scripts/qm-floor.ps1 <slug> -Project <dir>` (base default: the repo's main branch; `-Base <branch>` overrides).
  It scans `main...fm/<slug>`, so run it only after the commit. Treat `FLOOR:` lines or `review: needed` as reasons for a result review.
- Backlog edits, one line each (`<dir>/.firstmate/backlog.md`):
  - `powershell -NoProfile -ExecutionPolicy Bypass -File <skill>/scripts/qm-board.ps1 show -Project <dir>`
  - `... qm-board.ps1 add <slug> -Status <s> [-Who <text>] [-Note <text>] -Project <dir>`
  - `... qm-board.ps1 set <slug> <status> [-Who <text>] [-Note <text>] -Project <dir>`
  - Statuses: queued, in-review, running, blocked-on-captain, done, done (retired), failed, cancelled.

## Report file (`.firstmate/reports/<slug>.md`)
```
STATUS: done | blocked | failed
Changed: <paths / branch / commits>
Verified: <how>
Skipped / risk: <anything deliberately left out, and the risk>
```

## Coding tasks only: work rules
Paste into the brief's `## Rules` when the task writes or changes code (not scouting, docs or research). `qm-brief.ps1 new -Coding` pastes the lines between the markers below (single source).
<!-- coding-rules:start -->
```
- Scope: before editing, find the callers, tests, fixtures, config and exports your change touches; update them too, or say why not.
- Take the first rung that works: (1) does the code you add need to exist at all? (never applies to what the Spec asks for)
  (2) does the codebase already have it (grep for a helper)? (3) standard library or platform? (4) a dependency already installed?
  (5) one line? (6) only then the minimum new code.
- Never cut: validation at trust boundaries, data-loss handling, security, accessibility, error handling callers rely on,
  tests, or anything the captain asked for.
- Prefer the smallest change that fully meets the brief. Do not push back on or stall over the brief's scope.
- "Skipped / risk" in your report names anything deliberately left out.
```
<!-- coding-rules:end -->

Coding work rules adapted from github.com/DietrichGebert/ponytail (MIT).
