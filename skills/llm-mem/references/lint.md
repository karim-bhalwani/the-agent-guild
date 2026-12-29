# Lint Checks

Load when the user asks for a health check of the mem.

Quality checks on the mem. Two categories with different authority levels.

## Deterministic Checks (auto-fix)

Fix these automatically:

**Index consistency** - compare `llmmem/mem/index.md` against actual `llmmem/mem/` files (excluding index.md and log.md):

- File exists but missing from index → add entry with `(no summary)` placeholder.
- Index entry points to nonexistent file → mark as `[MISSING]` in the index.

**Internal links** - for every markdown link in `llmmem/mem/` article files (body and Sources metadata):

- Target does not exist → search `llmmem/mem/` for a file with the same name elsewhere.
  - Exactly one match → fix the path.
  - Zero or multiple matches → report to user.

**Raw references** - every link in a Raw field must point to an existing `llmmem/raw/` file:

- Target does not exist → search `llmmem/raw/` for a file with the same name.
  - Exactly one match → fix the path.
  - Zero or multiple matches → report to user.

**See Also** - within each topic directory:

- If article A links to article B in its body and B's See Also does not link back to A, add the reciprocal See Also link.
- Remove links to deleted files.

## Heuristic Checks (report only)

Report findings without auto-fixing:

- Factual contradictions across articles
- Outdated claims superseded by newer sources
- Missing conflict annotations where sources disagree
- Orphan pages with no inbound links from other mem articles
- Missing cross-topic references
- Concepts frequently mentioned but lacking a dedicated page
- Archive pages whose cited source articles have been substantially updated since archival

## Post-Lint

Append to `llmmem/mem/log.md`:

```
## [YYYY-MM-DD] lint | <N> issues found, <M> auto-fixed
```
