# Cutting Work Into Slices

The Plan Template in `SKILL.md` defines the format. This page helps with the split.

## Steps

1. List the observable behaviors from the acceptance criteria (`AC-*`). If there are none, take them from the request.
2. Choose the thinnest one that runs end to end. It becomes slice 1, because it proves that the layers connect.
3. Order the rest by risk: the slice most likely to change the design comes first.
4. Put setup into the first slice that needs it. Give it a step of its own only when several slices share it.
5. For each slice, name the files, the `AC-*`, the check command, and the steps it depends on.

## Test for a Slice

- You can show or test it as soon as it is done.
- It includes its own test. No later step "adds the tests".
- It leaves the full suite green.

## Too Big or Too Many

- A slice with several behaviors: split by behavior, input type, or error case, not by layer.
- More than 10 steps: split the work into two plans, each of which delivers something usable.

## Exceptions

Migrations, dependency upgrades, and wide mechanical changes may not split by behavior. Use steps that each keep
the system working: add the new form, move the callers, then remove the old form.
