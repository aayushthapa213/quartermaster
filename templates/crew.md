# Crew file — <project name>

> Copy to `<project>/.firstmate/crew.md` and fill in. The quartermaster skill reads this at every intake.
> Keep it short and current: it's the single source of truth for how this voyage runs.

## Captain's goal
<one or two lines in the captain's words>

## Roster
| Name (Herdr agent) | Role | Model | Lifetime | Notes |
|---|---|---|---|---|
| (this session) | First mate | opus | voyage | plans, second review, verifies, reports |
| fm-assistant | Assistant (captain's reviewer) | opus (fable only if the captain opts in and has credits) | one batch, then closed | first review of every brief/plan/deploy |
| fm-<slug> | Crewmate (routine) | haiku | one task | |
| fm-<slug> | Crewmate (skilled) | sonnet | one task | |
| fm-<tool> | Specialist | sonnet | one task | e.g. Blender |
| fm-<tool>-overseer | Overseer | sonnet | with specialist | watches only, never edits |

## Context window
Context window: 1000000
<!-- tokens of the first mate's model; the handoff hook warns at 30%/35% of this -->

## Stack and tools
- <framework, libraries, external tools and their paths>

## Quality bar
- <what "good" means here; what the assistant and overseers check against>

## Protected files
- README.md
- VISION.md
- ARCHITECTURE.md
- <launch files: package.json, lockfile, config, start scripts…>

## Decisions (dated)
- YYYY-MM-DD: <decision>

## Open questions
- <only things that still need the captain>
