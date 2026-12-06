# Quartermaster

One liaison, a crew behind it: a Claude Code skill for Windows where the captain talks to a single first mate. The first mate splits the ask into tasks, gets every brief reviewed, dispatches cheap crewmates through Herdr, checks their work and reports plain outcomes. `.firstmate/HANDOFF.md` keeps the voyage alive across compaction and new sessions.

## Table of contents
- [Layout](#layout)
- [Install](#install)
- [How a voyage runs](#how-a-voyage-runs)
- [Rules for changes](#rules-for-changes)
- [Credits](#credits)

## Layout
| Path | Purpose |
|---|---|
| `SKILL.md` | The skill itself: hard rules, tiers, review gate, lifecycle, watch, handoff, shortcuts. |
| `references/briefs.md` | Brief and report templates for crewmates. |
| `references/herdr.md` | Dispatch and supervision commands (Herdr backends, model flags, wait/read/prompt). |
| `references/protect.md` | Protected files: guard, unlock, vault. |
| `references/retire.md` | Retire and stow: archive, close tab, remove worktree. |
| `references/specialists.md` | Specialist and overseer pairs for domain tools. |
| `references/handoff.md` | HANDOFF.md upkeep, the 35% compaction trigger, resuming after compaction or a restart. |
| `scripts/qm-watch.ps1` | Crew watch: one check prints `OK` or only the problems; `-Loop` repeats it every 20 minutes in the background and exits only on a new problem, `crew empty` or after 8 hours. |
| `scripts/qm-doctor.ps1` | One-command readiness check of a project (built by another crewmate). |
| `scripts/qm-retire.ps1` | Retire a finished crewmate; refuses dirty worktrees. |
| `scripts/qm-board.ps1` | Read or edit the backlog (`show`, `add`, `set`) in one line per call. |
| `scripts/qm-lint-brief.ps1` | Structural and risk check of a brief before review (`-Final` before dispatch). |
| `scripts/qm-dispatch.ps1` | Review-gated start of one crewmate (worktree or tab, agent, prompt, board) in one call. |
| `scripts/qm-floor.ps1` | Mechanical shortcut scan of a crewmate's committed work; says whether a review is needed. |
| `scripts/qm-land.ps1` | Landing in one or two calls: `check <slug>` (temp merge, tests, floor, VISION.md) and `merge <slug> [-Push] [-DeleteBranch]` (retire, merge, HANDOFF refresh; pushes only with `-Push`). |
| `scripts/qm-brief.ps1` | `new <slug> [-Coding] [-Minutes n]` writes a brief skeleton with the standard rules and absolute paths. |
| `scripts/qm-review.ps1` | `start`, `fold`, `close`: review gate in three calls. |
| `scripts/qm-context.ps1` | Hook: warns at 30% and 35% context, and hints at session start to read HANDOFF.md. |
| `scripts/install-handoff.ps1` | Adds the handoff hooks and the 35% compact window to one project's `.claude/settings.json`. |
| `guard/` | The protection guard (`protect.ps1` hook, `vault.ps1` backups, `install.ps1`, `common.ps1`). |
| `templates/crew.md` | Per-project crew file (roster, stack, protected files, decisions, context window). |
| `templates/VISION.md` | Per-project fixed vision (what we're building, non-negotiable goals, who for, out of bounds). |
| `references/vision.md` | How VISION.md is drafted, confirmed, protected and changed. |
| `templates/HANDOFF.md` | Per-project handoff file (goal, decisions, crew, watch, escalations, next steps, paths). |
| `scripts/qm-handoff.ps1` | `refresh` rewrites the mechanical parts of HANDOFF.md (stamp, Crew, Watch id, State of main); `decision "<text>"` adds a dated decision (refuses past 120 lines). |
| `tests/` | Scratch-dir tests for the context hook, the installer, and the board, lint, dispatch, floor, land, brief, review, handoff, watch and doctor scripts. |
| `tests/run-all.ps1` | Runs every `tests/test-*.ps1` and prints one line per suite, then `ALL PASS` or `FAILED: <names>`. |
| `backups/` | Dated copies of earlier `SKILL.md` versions. |

## Install
1. Skill folder: `git clone <this repository> ~/.claude/skills/quartermaster`. Needs Windows PowerShell 5.1, git and Herdr. Tested with Herdr 0.9.5, Claude Code 2.1.337, Windows PowerShell 5.1, git.
2. Guard (per project, once, with the captain's OK): `powershell -NoProfile -ExecutionPolicy Bypass -File <skill>\guard\install.ps1 -Project <dir>`. Details: `references/protect.md`.
3. Handoff (per project, once): `powershell -NoProfile -ExecutionPolicy Bypass -File <skill>\scripts\install-handoff.ps1 -Project <dir>`. It backs up and edits only `<dir>\.claude\settings.json` (add `-Local` for `settings.local.json`) and never touches `~\.claude\settings.json`. Details: `references/handoff.md`.
4. Say "quartermaster" in Claude Code.

## How a voyage runs
1. Intake: on a project's first voyage the captain confirms `VISION.md` once (fixed, protected, never edited afterwards). The first mate reads `.firstmate/crew.md` and the backlog, and splits the ask into ship and scout tasks.
2. Review gate: each brief is written to `.firstmate/briefs/` and checked by `qm-lint-brief.ps1`, then a fresh reviewer checks it against `VISION.md`; nothing starts unreviewed.
3. Dispatch: `qm-dispatch.ps1` starts each crewmate in its own Herdr tab on the cheapest model that fits, and `qm-watch.ps1 -Loop` runs in the background (wakes the first mate only on a problem).
4. Supervise and verify: the first mate waits on completions, checks the work and corrects it at most twice.
5. Retire at once: a verified crewmate is archived and closed with `qm-retire.ps1`.
6. Report: one short block per task; real decisions go to the captain, nothing is merged or pushed without the captain's word.
7. Throughout, `.firstmate/HANDOFF.md` is updated at each milestone; after compaction or a restart, "ahoy" reads it first.

## Rules for changes
- Protected files (listed in the project's `crew.md`) are edited only by the first mate, with the captain's OK, after a vault snapshot. Never touch `.firstmate/guard/`.
- Guard scripts (`guard/*.ps1`) change only on the captain's request.
- No AI attribution anywhere: no Co-Authored-By trailer, no Generated-with line in commits, PRs or files.
- Run PowerShell scripts with `-NoProfile -ExecutionPolicy Bypass -File`, never inside `-Command`. Hook output stays ASCII.
- Keep `SKILL.md` small; put details in `references/`. Run `tests/test-context.ps1` and `tests/test-install.ps1` after changing the hook scripts. Run `tests/run-all.ps1` after any change (it runs every suite); a single suite is enough while iterating on one script.

## Credits
Adapted from github.com/kunchenguid/firstmate (MIT); work-style rules inspired by github.com/DietrichGebert/ponytail (MIT).
