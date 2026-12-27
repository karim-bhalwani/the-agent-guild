# Description and Routing

Load when writing or fixing a skill description, or when a skill loads for the wrong requests.

## How Routing Works

Hosts keep every skill's name and description in context and load a body only when the
description matches the request. The description is the only text the router sees, so it must
carry the trigger vocabulary on its own.

## Description Formula

`<Capability in one sentence>. USE FOR: <task>, <task>, <task>. DO NOT USE FOR: <near miss> (use <owner>), <near miss> (use <owner>).`

- **Capability first.** Lead with the verb and object the skill acts on.
- **Third person.** "Creates...", not "I create..." or "You can...".
- **User vocabulary.** Use the words a user types ("slow query", "flaky test"), not internal labels.
- **Concrete tasks.** List 3 to 6 tasks. Prefer nouns the user names (files, tools, errors).
- **Named owners.** Every `DO NOT USE FOR` item names the skill or agent that owns it.
- **Limits.** At most 1024 characters and no angle brackets.

## Before and After

Weak: `Helps with testing.`

Strong: `Writes and runs visible tests first from acceptance criteria. USE FOR: Red/Green/Blue cycles, reproducing a bug with a failing test, reviewing test quality. DO NOT USE FOR: writing the spec (use architect), debugging an unknown failure (use systematic-debugging).`

## Trigger Checks

Write the prompts before the description is final.

- **Positive prompts:** 3 or more requests the skill must win, phrased differently from the description.
- **Near-miss negatives:** 2 or more requests that share vocabulary but belong to another owner. These test the `DO NOT USE FOR` boundary; random unrelated prompts test nothing.
- **Pass condition:** positives rank the skill first or in the host's top results; near misses rank their owner above it.

## Collisions

When two descriptions compete for the same prompts:

1. Decide which skill owns the overlapping task. One owner per task.
2. Remove the task from the other description's `USE FOR` and add it to its `DO NOT USE FOR` with the owner.
3. If the two skills cannot be separated by task, merge them and keep one name.
4. Re-run positive and near-miss prompts for both skills.

## Common Failures

| Symptom                    | Likely cause                              | Fix                                     |
| -------------------------- | ----------------------------------------- | --------------------------------------- |
| Never loads                | Description uses internal jargon          | Add the user's words for the task       |
| Loads for everything       | Capability is generic ("helps with code") | Narrow to the specific object and verb  |
| Loads instead of a sibling | Overlapping `USE FOR` items               | Assign one owner; add the exclusion     |
| Loads, then is ignored     | Body restates basics; key rule buried     | Lead the body with the non-obvious rule |
