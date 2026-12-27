# Context Cache Protocol

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

Use the session context cache to avoid redundant reads across agent handoffs. The cache is a convenience, not a source of truth.

Query a project-relative path:

```text
uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/context-engineer/scripts/context_cache.py" query --path <FILE_PATH>
```

| Exit code | Result | Required action |
| --- | --- | --- |
| `0` | HIT | Use the cached summary. Read a selected formal spec, such as `SPEC.md`, in full; a summary never replaces its contract. |
| `1` | MISS | Read the file directly. |
| Anything else | Error | Log a warning, read the file directly, and continue without relying on the cache. |

The script prints normal `MISS:` results to stdout. If exit 1 accompanies an error on stderr, such as a missing `SESSION_STATE.md`, log a warning and read the file directly.

If the script is missing or execution fails, log a warning and read the file directly. Cache failures do not halt the workflow.

The `add` and `clear` commands are disabled until state-file paths can be
handled safely across platforms. Do not retry or bypass this restriction.
Do not treat existing cache entries as fresh without checking their source.

Cache entries are session aids. Verify current source files directly when complete or authoritative content is needed.
