Read when a crewmate's task is verified done or cancelled, and at stow.

# Retire and stow

## Retire a crewmate
When its task is verified **done** (or the captain cancels it), in this order:
1. **Keep the data.** Make sure its work is committed on its branch (or merged locally with the captain's OK) and
   that `.firstmate/reports/<slug>.md` exists. Save its last output:
   `herdr agent read fm-<slug> --source recent-unwrapped --lines 300 > .firstmate/archive/<slug>/transcript.txt`,
   and copy its files into `.firstmate/archive/<slug>/` under distinct names: `brief.md`, `review.md`,
   `result-review.md` (if any), `report.md` (they share the slug name, so never copy them in with their original names).
2. **Kill it.** `herdr tab close <tab-id>` (backend B: `TaskStop` if still running).
3. **Delete it.** If it had a worktree and its branch is merged (or archived as a branch), remove the checkout with
   `herdr worktree remove`. Keep the branch itself unless the captain says to delete it.
4. Mark the backlog line `done (retired)`.

A failed or blocked crewmate is retired only after its data is saved and the captain has seen the failure.
When the last crewmate retires, cancel the watch (CronDelete / stop the loop).

## Stow (wrap up)
Finish or retire the running crewmates (saving their data), cancel the watch, update the backlog, give a final report.
The reviewer is already closed after each batch; close any still open.
