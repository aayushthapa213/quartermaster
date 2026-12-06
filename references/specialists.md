Read when a task needs a domain tool (Blender, video, audio...) or a quality overseer.

# Specialist + overseer pairs

For a domain tool, dispatch a **specialist** (Sonnet) that does the work and an **overseer** (Sonnet or Haiku)
that only watches it: it reads the specialist's scripts, logs and renders and checks them against the realism and
quality bar in `.firstmate/crew.md`. The overseer writes findings to `.firstmate/reviews/<slug>-overseer.md`; you
relay them to the specialist as corrections. The overseer never edits files and is retired together with its specialist.

Both go through the review gate and the retire procedure like any crewmate (`references/retire.md`).
