Read at the first voyage in a project (intake), and when the captain says "change the vision".

# VISION.md: the fixed goal of the project

`<project>/VISION.md` (project root; template `templates/VISION.md`, <=30 lines) holds what the project is for and must stay: what we're building, non-negotiable goals, who it's for, out of bounds. The captain sets it once. It never changes unless the captain explicitly says "change the vision".

## First voyage (intake), in this order
1. If `<project>/VISION.md` is missing, draft it from the captain's words (template). Do not invent goals.
2. Ask the captain to confirm it in one AskUserQuestion. This is the only time you ask about it.
3. Write `VISION.md` with the date in its last line. It is a built-in protected path, so the guard blocks this first write too: write `VISION.md` into `.firstmate/guard/unlock.txt` (Write tool) first, then write the file, then delete `unlock.txt`.
4. Add `VISION.md` to `## Protected files` in `.firstmate/crew.md` (the guard then blocks edits).
5. Take the vault snapshot (`references/protect.md`) so later changes are detectable.

## After that
- Read-only. Crewmates get one line in the brief (`Vision: VISION.md ...`), not the text.
- The reviewer checks every brief against it. A brief that conflicts with it is `stop`.
- To change it, the captain must say "change the vision"; then use the unlock + vault flow in `references/protect.md`.

## Known holes
- `VISION.md` is a built-in protected path (`FmBuiltIn` in `guard/common.ps1`), so removing its line from `.firstmate/crew.md` does not unprotect it.
- A guard running from the main project does not see edits inside a crewmate's worktree. Before merging any branch, check `git diff main..<branch> -- VISION.md` is empty; if not, do not merge, tell the captain.
