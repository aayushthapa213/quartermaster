Read when a crewmate's task is verified done or cancelled, and at stow.

# Retire and stow

## Retire a crewmate
**Retire at once.** When a crewmate's report says done and you've verified it, run `qm-retire` immediately; never
leave finished sessions open (each costs memory). If verification fails, correct it first, then retire when it is
done. A `retire me: <slug>` line from the watch means you missed one: verify and retire it.

```
powershell -NoProfile -ExecutionPolicy Bypass -File <skill>/scripts/qm-retire.ps1 <slug> -Project <project> [-DryRun] [-Force]
```
In this order, it:
1. **Refuses** (one line, exit 1) if `.firstmate/reports/<slug>.md` is missing or its STATUS is not done (`-Force`
   overrides, only after the captain has seen a blocked/failed result), or the crewmate's worktree has uncommitted
   changes (rule 5: never throw away unlanded work). A read-only crewmate working in the project root has no worktree
   and is never refused for the first mate's own changes.
2. **Archives** the last output (`herdr agent read fm-<slug> --source recent-unwrapped --lines 300`) to
   `.firstmate/archive/<slug>/transcript.txt`, and copies the brief, review and report there as `brief.md`,
   `review.md`, `report.md`. If the transcript cannot be saved it refuses and leaves the tab open.
3. **Closes the tab** (`herdr tab close <tab_id>`; backend B: `TaskStop` if still running).
4. **Removes the worktree** with `git worktree remove` (no `--force`) when it is a listed, non-main worktree on branch
   `fm/<slug>`. The branch is kept unless the captain says to delete it.
5. **Marks the backlog** line (backs up `backlog.md.bak`, edits exactly one line) as `done (retired)`.
6. Prints `retired <slug>: <n> files archived, tab closed[, worktree removed]`.

Commit or merge its work (with the captain's OK) before retiring if it is not yet on its branch.
A failed or blocked crewmate is retired only after the captain has seen the failure.
When the last crewmate retires, the watch loop ends by itself with `crew empty`.

## Landing
`qm-land check <slug>` first: it merges `fm/<slug>` into a temp worktree of the base, runs the tests there, runs `qm-floor`
and checks `VISION.md` is untouched, then prints one `PASS ...` or `FAIL ...` line. After verifying the report, run
`qm-land merge <slug> [-Push -DeleteBranch]` (`powershell -NoProfile -ExecutionPolicy Bypass -File <skill>/scripts/qm-land.ps1 ...`).
It dry-runs `qm-retire` for every refusal, merges (fast-forward, else a merge commit; a conflict aborts and retires nothing),
then retires, refreshes HANDOFF.md and prints `landed <slug> -> <base> <sha>`. Pass `-Push` only after the captain's word
or a standing authorization recorded in `crew.md`; it never forces and `-DeleteBranch` uses `git branch -d`.

## Stow (wrap up)
Finish or retire the running crewmates (saving their data; the watch loop then ends), update the backlog, give a final report.
The reviewer is already closed after each batch; close any still open.