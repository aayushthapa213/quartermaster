Read before the first edit to a protected file, when installing the guard, or when the vault reports a problem.

# Protected files: guard, unlock, vault

`crew.md` lists the project's protected files (always including README.md, ARCHITECTURE.md and the files that
launch the project). Install the guard once per project, after filling in that list:
`powershell -NoProfile -ExecutionPolicy Bypass -File <this skill's folder>/guard/install.ps1 -Project <project>`.
It copies `protect.ps1`, `vault.ps1` and `common.ps1` into `.firstmate/guard/`, adds the hook to
`.claude/settings.json` and takes the first snapshot; the captain then restarts Claude Code in the project.
Run the vault with `powershell -NoProfile -ExecutionPolicy Bypass -File .firstmate/guard/vault.ps1 <snapshot|check [-Restore]|list>`
(always `-File`, never inside `-Command`, or the guard treats it as an inline script).
To change a protected file: `vault.ps1 snapshot`, write its path to `.firstmate/guard/unlock.txt` with the
Write tool, make the change, `vault.ps1 snapshot <path>`, then delete `unlock.txt`.
Never run `guard/install.ps1` or `guard/protect.ps1` yourself except for the install above; never touch `.firstmate/guard/` otherwise.
`VISION.md` is a built-in protected path, so removing it from crew.md does not unprotect it.

Three layers keep them safe:
1. **Git history**: a local git repo; protected files are committed after every approved change.
   Nothing is pushed anywhere without the captain's word.
2. **Hook**: the project's `.claude/settings.json` has a PreToolUse hook (`.firstmate/guard/protect.ps1`)
   that blocks Edit/Write and destructive shell commands on protected paths. To change one, the first
   mate (with the captain's OK) writes the path to `.firstmate/guard/unlock.txt`, which opens it for 10 minutes.
3. **Vault**: before and after every approved change, copy the file to `.firstmate/vault/<date>/` and append its
   SHA-256 to `.firstmate/vault/checksums.txt`. At every watch, check that each protected file exists and matches
   its last checksum (`vault.ps1 check -Restore`); restore from the vault and tell the captain if it doesn't.
