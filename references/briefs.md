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
## Rules
- Do not merge, push, publish, or delete anything outside your worktree/scratch.
- Never edit, move or delete a protected file (listed in .firstmate/crew.md).
- Never touch .firstmate/guard/ (the guard and its unlock file).
- Commits, PRs and files carry no AI attribution (no Co-Authored-By trailer, no Generated-with line).
- Report to the first mate (whoever briefed you); shared state is in .firstmate/.
- Do not ask the captain; if blocked on a real decision, stop and return
  BLOCKED: <the decision, options, your recommendation>.
- End with: STATUS (done|blocked|failed), what changed (paths/branch),
  how you verified it, anything left open. Write it to .firstmate/reports/<slug>.md too.
```

The guard scans whole command text, so write briefs that quote dangerous commands with the Write tool, not a shell heredoc.

## Checks (first mate runs these)
Run from the first mate's shell; `<skill>` is the skill folder, `<dir>` the project.
- Before the review gate: `powershell -NoProfile -ExecutionPolicy Bypass -File <skill>/scripts/qm-lint-brief.ps1 <slug> -Project <dir>`.
  Fix every `LINT:` line. `RISK:` lines go to the reviewer. A clean brief prints `ok`.
- Before dispatch: the same command with `-Final` added (also requires a filled Assistant's advice).
- After a ship crewmate commits: `powershell -NoProfile -ExecutionPolicy Bypass -File <skill>/scripts/qm-floor.ps1 <slug> -Project <dir> -Base main`.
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
Open: <anything left>
```
