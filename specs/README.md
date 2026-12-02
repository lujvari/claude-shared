# Specs

Each spec here is one behaviour change, `NNNN-slug.md`, with its plan at
`plans/NNNN-slug.md`. `CURRENT.md` is the current behaviour, built from the
done specs.

## Which repo holds a spec

This checkout is shared by two boxes: `cd-tools` (claude-docker) and
`cd-stage` (`tools/stage-broker`). Specs are split by what they change:

- **Broker only** (`tools/stage-broker/*.py`, nothing in this repo): the spec
  goes in `tools/stage-broker/specs/`, with its own numbering and its own
  `CURRENT.md`.
- **This repo, or both sides** (`run.sh`, `lib/stage.sh`, launchers, image,
  entrypoint, with or without a broker change): the spec stays here. Example:
  0017, where `run.sh` labels staged boxes and the broker checks the label.

When a spec starts on one side and grows into the other, move it before
coding, and leave a pointer line below.

## Claiming a number

Either box claims the next number here by committing an empty draft first,
before writing the body:

```markdown
# NNNN — <title>

**Status:** draft
```

Commit it by path (`git commit -- specs/NNNN-slug.md`) right after a
`git pull`, so both boxes see the claim. If the number is already taken when
you pull, take the next one. `tools/stage-broker/specs/` numbers are claimed
the same way, independently of these.

## Moved out

Numbers here are not reused.

- 0011 (broker state outside the code tree) is now
  `tools/stage-broker/specs/0001`, plan included (`0bcad3c`).
- 0016 (owner commands on a compose error) is now
  `tools/stage-broker/specs/0002`, plan included (`0bcad3c`).
