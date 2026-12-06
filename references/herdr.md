Read before the first dispatch of a voyage, and whenever you wait on, read or correct a crewmate.

# Dispatch and supervision commands

Every crewmate runs somewhere the captain can **watch it and type into it**. Pick the backend once per session.

## A. Herdr (default when `HERDR_ENV=1`)
Each crewmate is a real `claude` session in its own Herdr tab.

**Fast path (use first):**
`powershell -NoProfile -ExecutionPolicy Bypass -File <skill>/scripts/qm-dispatch.ps1 <slug> -Tier <haiku|sonnet|opus> -Project <dir> [-Plain]`
does the worktree or tab, start, trust prompt, brief pointer prompt and poll in one call. It also runs `qm-board set <slug> running`, so do not update the board again.
It refuses until the brief has a review (`VERDICT: go` or `VERDICT: change`) and a non-empty Assistant's advice. `-DryRun` prints the steps and starts nothing.
Dispatch ends by refreshing HANDOFF.md (last output line `handoff refreshed: ...`) when the project has one.
Reviewer: `powershell -NoProfile -ExecutionPolicy Bypass -File <skill>/scripts/qm-dispatch.ps1 assistant -Reviewer -PromptFile <file> -Project <dir>` (Tier defaults to opus; no gate, no board).
If `herdr agent start` fails on the folder-trust dialog, `herdr agent send-keys fm-<slug> down enter` picks "Yes, I trust this folder".

**Manual fallback** (the same steps by hand, only when qm-dispatch cannot run):
```bash
test "${HERDR_ENV:-}" = 1                       # must be inside a Herdr pane; otherwise use backend B
# ship task in a git repo → its own worktree tab:
herdr worktree create --cwd "<repo>" --branch fm/<slug> --label "fm:<slug>" --no-focus --trust-repository
# anything else → a plain tab:
herdr tab create --workspace "$HERDR_WORKSPACE_ID" --cwd "<dir>" --label "fm:<slug>" --no-focus
# read the root pane id from the JSON (.result.root_pane.pane_id), then start it ON ITS TIER'S MODEL:
herdr agent start fm-<slug> --kind claude --pane <pane-id> -- --permission-mode auto --model <haiku|sonnet|opus>
herdr agent prompt fm-<slug> "Read your brief at <abs path> and follow it."   # no --wait; submit all briefs first
```
- The reviewer (assistant) is a fresh session per batch of briefs, started the same way as `fm-assistant` in tab `fm:assistant` with `--model opus`, and closed (`herdr tab close`) after the batch
  (`--model fable` only if the captain opts in and has usage credits). See the review gate in SKILL.md.
- Write each brief to `.firstmate/briefs/<slug>.md` and prompt the crewmate with it (template: `references/briefs.md`).
  Tell it to also write its final STATUS block to `.firstmate/reports/<slug>.md`.
- Supervise with `herdr agent list`, `herdr agent wait fm-<slug> --timeout <ms>` (run it in the background
  with Bash `run_in_background` so you get woken when it finishes), and read results with
  `herdr agent read fm-<slug> --source recent-unwrapped --lines 150` or from the report file.
- `blocked` means the crewmate is at an approval or question prompt. Inspect it with `agent read`. Answer it with
  `agent send-keys` or `agent prompt` only when the answer is yours to give (hard rule 3); otherwise escalate.
- Send corrections with `herdr agent prompt fm-<slug> "<correction>"`.
- From Git Bash, prefix `MSYS_NO_PATHCONV=1` when the prompt starts with `/` (a slash command such as `/context`), or Git Bash turns it into a Windows path.
- `herdr agent wait` must include `--until done`: a finished crewmate goes to `done`, not `idle`.
- If the captain typed into a crewmate's tab, that input is authoritative. Take it into account at your next review.
- Never run `herdr server stop`.

## B. Claude Code agents (fallback, or when the captain asks)
Use the **Agent** tool with `model: "haiku" | "sonnet" | "opus"` per tier. Background subagents show up in
Claude Code's agents view. Put independent tasks in **one message** so they run in parallel. For ship tasks
in a git repo, pass `isolation: "worktree"`. Continue a crewmate (and the reviewer) with **SendMessage**.

Tell the captain which backend you're using in the plan line (e.g. "3 crewmates in Herdr tabs fm:*").

## Common to both
- Subagent type: `Explore` for read-only scouting, `Plan` for design, `general-purpose` for ship work, and a
  project-specific agent or skill when one fits.
- Give every crewmate a self-contained brief (`references/briefs.md`).

## Wait, verify, correct
- Wait on notifications: Agent-tool completions, or a background `herdr agent wait`. Don't poll in a loop, and never
  predict or invent a crewmate's result.
- **Watch loop.** After the first dispatch start `qm-watch.ps1 -Project <dir> -Loop` with Bash `run_in_background` (it sleeps 20 min between checks).
  It exits only on a new problem line, `crew empty` or `watch loop expired`; on its exit act on the lines, and restart it if crew remain.
  One loop per project (`watch loop already running` = it is alive, do nothing).
- When a crewmate finishes, **verify** it before you report: read the diff or key files, run the tests or a
  build if it's cheap, check the result against the definition of done.
- If it falls short, send it back (`herdr agent prompt` or **SendMessage**; both keep its context) with a precise
  correction. Try up to two times (going up one tier once if needed), then escalate to the captain.
- **BLOCKED** from a crewmate: answer it yourself if the answer follows from the captain's intent, the codebase or a
  convention. Escalate only when it really is the captain's call.
- **Time limit = checkpoint, never kill.** `qm-dispatch` prints `limit: <n> min; wait: ...` (ms timeout, n*60000) and records it in `.firstmate/limits.json`.
  On `over time: fm-<slug> ...` from `qm-watch` (without `(checkpoint sent)`) or a wait that timed out, send once:
  `herdr agent prompt fm-<slug> "Time limit reached. At the next safe point stop: if you are on an fm/ branch, commit your work in progress (message starts WIP); if not, do not commit, list the changed files in the report. Write your report with STATUS: blocked, what is done, what is left and your best estimate of the remaining time. Then stop and wait."`
  Do not re-prompt on later `(checkpoint sent)` lines. Then decide: extend (`herdr agent prompt fm-<slug> "continue for <n> more min"` and
  `qm-dispatch.ps1 <slug> -Extend <n>`, which sets the limit to elapsed + n and re-arms the watch), step up a tier, or escalate.
