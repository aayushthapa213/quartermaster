Read when you refresh HANDOFF.md, after a compaction or restart, or when a context hint appears.

# Handoff: surviving compaction and new sessions

`.firstmate/HANDOFF.md` (template: `templates/HANDOFF.md`, max 120 lines) is the first mate's memory on disk. Compaction can hit mid-task and usage limits can end a session, so the file must always be current.

## When to update
At every milestone: dispatch, verify, retire, escalation, captain decision. Edit only the sections that changed (do not rewrite the whole file each time; output tokens are the first mate's biggest cost). Also refresh it when a hook line says `Context 3x%: refresh .firstmate/HANDOFF.md now` (the hook already starts `qm-handoff.ps1 refresh` itself).
- After dispatch or retire run `qm-handoff.ps1 refresh -Project <dir>` instead of hand-editing Crew, Watch and State of main (it rewrites only the stamp, Crew rows, a new backlog cron id, and the State of main parentheses).
- Record decisions with `qm-handoff.ps1 decision "<text>" -Project <dir>`; it refuses past 120 lines, then prune.
- Hand-edit only Goal, Open escalations, Next 3 steps and Lessons.

## What it holds
Goal, decisions, crew roster (state, tab, branch, model), the watch (loop or job id), open escalations, next 3 steps, paths to briefs/reviews/reports. Details live in those files, not here.

## Compaction and crewmates
Crewmates run in their own Herdr sessions, so compacting the first mate does not stop them. After a compaction, or in a new session (usage limit hit, restart), "ahoy" means:
1. Read `.firstmate/HANDOFF.md`, then `backlog.md` (not the whole of every brief).
2. Re-check the crew: `herdr agent list`; compare with the Crew table; fix the table.
3. If any crewmate is running, the watch loop died with the old session: start `qm-watch.ps1 -Project <dir> -Loop` again in the background (SKILL.md, The watch).
4. Give the captain a status report and wait.

## The 35% trigger
Source: Claude Code docs. Verified live 2026-12-06 (Claude Code 2.1.337): in a project with install-handoff, `/context` shows `Auto-compact window: 350k tokens`, so the project setting overrides a user-level modelSettings value (400k there).
- `autoCompactWindow` (settings.json, also `modelSettings.<model>.autoCompactWindow`): a token count >= 100000 or "auto". Valid in any settings file. It is tokens, not a percentage. https://code.claude.com/docs/en/settings-reference#modelsettings and https://code.claude.com/docs/en/model-config#set-the-auto-compact-window
- `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE` (env var, 1-100): percent of the auto-compact window at which compaction triggers. https://code.claude.com/docs/en/env-vars#variables
- `scripts/install-handoff.ps1 -Project <dir>` writes `autoCompactWindow` = 35% of the context window (from `crew.md`, default 1000000, floor 100000) into the project's `.claude/settings.json`. That is the automatic part. Claude Code keeps an autocompact buffer (~33k) below the window, so compaction starts near 317k (~32% of 1M); the 30% hook line (300k) still comes first. A new session already uses ~44k (tools, MCP, skills) before any work.
- Hooks (`scripts/qm-context.ps1`) only warn. A hook cannot run /compact. At >=30% it injects a refresh line, at >=35% a "compact now" line, once per crossing (state in `.firstmate/.ctx-state`).
- SessionStart hint (startup|resume|clear|compact): "read VISION.md if present, then .firstmate/HANDOFF.md". It does not inject file contents.

## Context window size
`qm-context.ps1` divides by the window: `crew.md` line `Context window: <tokens>`, else the `-Window` parameter, else 1,000,000. Set the line when the model's window is not 1M, or the warnings fire at the wrong usage.

## Install
`powershell -NoProfile -ExecutionPolicy Bypass -File <skill>/scripts/install-handoff.ps1 -Project <dir>` (idempotent, writes a `.bak` of the settings file first, refuses `~` and `~/.claude`, never touches `~/.claude/settings.json`).
