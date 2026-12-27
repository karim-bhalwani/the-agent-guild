# Self-Review Checklist (Step 6)

Before declaring work done or handing off to Guardian:

1. **Re-read changed files** - scan the actual diff, not just tool output
2. **Intent check** - does the change solve the problem stated in the spec/mini-contract, not a different problem?
3. **Debris sweep** - remove dead imports, commented-out code, debug prints, unresolved TODOs, and hardcoded paths; confirm no secrets remain and any new dependencies are justified in the plan
4. **Readability gut-check** - would a new team member understand this without asking the author?
5. **Comment and suppression audit** - apply the keep-list below to comments and suppressions added or changed in this diff
6. **Fix in-place** - if any issue is found, fix it now (don't log it for later)

## Comment Keep-List and Suppression Audit

Scope: only comments and suppressions this diff adds or modifies. Pre-existing comments are out of scope unless the task covers them.

**Keep only these comments:**

1. Legal or license headers and required file version stamps.
2. Public API docstrings that define input, output, and error contracts.
3. Non-obvious behavior forced by an external vendor, OS, or protocol that we cannot reshape. Cite the issue, RFC, or doc.
4. `minion:` ceiling comments required by the Simplicity Ladder (they name a known ceiling and upgrade path).

**Delete everything else**, including phase narration (`# Phase 1: load data`), restated code, and defensive alibis.

**Convert our-code surprises into structure.** A comment that explains a surprise or workaround in our own code (`# IMPORTANT`, `# do not remove`, `# hack for now`) signals a design problem. Replace it by renaming the symbol, extracting a function, or encoding the constraint in a type or test, then delete the comment.

**Suppression audit.** Every `# noqa`, `# type: ignore`, `@ts-ignore`, or `eslint-disable` in the diff must either be removed by fixing the underlying code or carry the specific rule ID plus a short reason it is a false positive or style-only (for example, `# noqa: E402` after a required `sys.path` setup). A bare suppression is not acceptable.

**Loosened checks.** The same rule applies to configuration. Do not widen a lint, type-check, or coverage exclusion, disable a rule, lower a threshold, let a CI step fail (`continue-on-error`, `|| true`), or skip commit hooks (`git commit --no-verify`) to get a passing result. Fix the code. If the check itself is wrong, leave it as it is, say why, and ask the user before you change it.

This is a semantic review ("did I do the right thing well?"), not a mechanical gate ("did the linter pass?"). It complements, not replaces, direct evidence verification.
