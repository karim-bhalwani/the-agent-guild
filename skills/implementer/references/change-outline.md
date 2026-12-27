# Change Outline (Step 8)

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

Write a short, reviewer-facing outline when a change is handed to `guardian` or a human reviewer. The outline explains why the change exists and the shape of the implementation, so a reviewer can read the diff with the right mental model.

The outline is text only. Return it in the response or the review handoff; do not commit, push, or edit a pull request to publish it.

## Template

````markdown
## Why the change

{Exactly one sentence: the problem solved and what becomes possible.}

## Special things to note

- {1-3 bullets: migrations, compatibility constraints, deliberate omissions, or surprising decisions. Write "None." when nothing applies.}

## Change outline

{One short line of context per view.}

```diff
{The smallest view that shows the shape of the change.}
```

## For the human reviewer

- **Hardest to undo:** {the riskiest change, and what reverting it takes}
- **Not checked:** {what was not run, and why, or "Nothing."}
````

## Choosing Views

Use the canonical selection rules in
[`<copilot-home>/skills/core-guidance/references/research-and-handoff.md`](../../core-guidance/references/research-and-handoff.md).
For a change outline, derive every selected view from the completed diff. Most changes need one or
two views; omit any view that did not change.

## Rules

- Use a `diff` block when an existing shape changes; show the full target shape when most of it is new.
- Keep only the calls, files, fields, and boundaries a reviewer needs; this is not a file-by-file changelog.
- Derive every view from the actual diff. Never describe behavior that the diff does not contain.
- Order views to tell the story: establish the contract or data structure first when the rest depends on it.
- Leave "For the human reviewer" out of anything sent to `guardian`. It is the author's own view, and the review must stay independent.
- Write plainly, as one engineer explaining a change to another.

## Example

````markdown
## Why the change

Saving an unchanged document rewrote the file on every save, so this change skips the write and returns the cached result.

## Special things to note

- Cache invalidation now happens on write; callers that wrote files directly must call `invalidate()`.

## Change outline

Save path now short-circuits unchanged content:

```diff
 on(save)
-  write content
+  if content is unchanged
+    return cached result
+  write new content
+  invalidate cache
```

File responsibilities after the split:

```diff
 src/
 ├── commands/
-└── storage.py
+└── storage/
+    ├── cache.py        # content hash and cached result
+    └── writer.py       # file writes and invalidation
```

## For the human reviewer

- **Hardest to undo:** The storage split. Reverting it also means restoring the old import path in every caller.
- **Not checked:** Two processes saving at the same time. No test covers it.
````
