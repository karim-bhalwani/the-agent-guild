---
name: "Git Commit Standards"
description: "Git commit message conventions: conventional commits, imperative mood, body wrapping, trailers, and subject discipline. Loads when editing COMMIT_EDITMSG."
applyTo: "**/COMMIT_EDITMSG"
version: "2.0.4"
updated: "31-December-2026"
---

# Git Commit Standards

**Version:** 2.0.4 | **Updated:** 31-December-2026

## Commit Message Format

```text
<type>(<scope>): <subject>

<body>

<footer>
```

Append `!` after the scope, or after the type if there is no scope, only for breaking changes (for example `feat(api)!: drop v1 routes`).

## Type (Required)

| Type       | Purpose                                                 |
| ---------- | ------------------------------------------------------- |
| `feat`     | New feature or capability                               |
| `fix`      | Bug fix                                                 |
| `refactor` | Code change that neither fixes a bug nor adds a feature |
| `perf`     | Performance improvement                                 |
| `test`     | Adding or correcting tests                              |
| `docs`     | Documentation-only changes                              |
| `style`    | Formatting-only changes with no behavior change         |
| `build`    | Build system or dependency changes                      |
| `chore`    | Tooling or maintenance changes                          |
| `ci`       | CI/CD configuration changes                             |
| `revert`   | Revert a previous commit                                |

For reverts use the full original first line as the subject (for example `revert: feat(auth): add refresh token rotation`) and include `This reverts commit <sha>.` in the body.

## Scope (Optional)

The scope is the module, package, or layer affected, in lowercase hyphenated form (for example `feat(auth): add refresh token rotation`).

## Subject (Required)

- Use imperative mood: "add" not "added" or "adds"
- Do not capitalize the first letter
- No period at the end
- The entire first line (`<type>(<scope>): <subject>`) must be at most 72 characters, including type and scope.
- Describe WHAT and WHY, not HOW

**Good:** `feat(auth): add refresh token rotation`

**Bad:** `Added feature` (past tense, missing type), `fix: some changes` (vague)

## Body (Optional but Recommended for Non-Trivial Changes)

- Wrap at 72 characters
- Explain the motivation for the change
- Contrast with previous behavior
- Reference issue IDs: `Closes #42` or `Relates to SPEC.md §4.2`

## Footer (Optional)

- Separate footers from the body with one blank line. Write each footer as `Token: value` (git trailer format).
- Breaking changes: add `!` after the type or scope (`feat(api)!: drop v1 routes`), or a `BREAKING CHANGE: <description>` footer, or both.
- Co-authors: `Co-authored-by: Name <email>`. Preserve existing trailers added by Git, hooks, or the user unchanged. Add trailers only when explicitly requested or required by applicable instructions.
- References: `Refs: #42`, `See: ARCHITECTURE.md`

## Commit Size Discipline

- One logical change per commit
- Do not bundle unrelated changes
- If the commit has "and" in the subject, consider splitting it
- Maximum 200 lines changed (additions + deletions as reported by `git diff --staged --stat`), excluding lockfiles, snapshot files, and any files under `dist/`, `build/`, or `generated/`.
- If a single logical change (e.g., a mechanical rename or move) unavoidably exceeds 200 lines, keep it as one commit and state the reason in the body (e.g., `Large diff: mechanical rename of X to Y`). Never split one logical change into non-functional partial commits to satisfy the size limit.
- If the staged diff exceeds 200 lines and contains multiple logical changes, do not write a combined message. Abort the commit and tell the user which files or changes to unstage and commit separately.

## What NOT to Do

- Do not commit secrets, credentials, or `.env` files because credentials in git history pose security risks
- Do not commit `__pycache__/`, `node_modules/`, or build artifacts
- For multi-line messages in non-interactive sessions, write the message to a file and run `git commit -F <file>`, or pass one `-m` per paragraph.
- Do not bypass commit hooks with `--no-verify` because hooks enforce repository safety and quality gates
- Do not amend pushed commits (only amend local, unpushed commits)
- Before committing, review `git diff --staged` for secrets and unrelated changes.
