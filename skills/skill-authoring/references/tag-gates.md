# The Agent Guild Repository Gates

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

Load when working inside The Agent Guild repository. These paths and commands do not exist
after skills are installed to `<copilot-home>/skills`.

## Start From the Template

Copy `templates/skill/` to `skills/<name>/`. Set `name` to the directory name.
Delete the copied `README.md` and the bundle folders the skill does not use.

## Repository Rules

- The description contains the literal markers `USE FOR` and `DO NOT USE FOR`. Routing ranks only the text before `DO NOT USE FOR`.
- The body has a completion heading (for example Definition of Done, Verification, Exit Criteria) and a misuse heading (for example Common Rationalizations, Red Flags, Constraints, Stop Conditions).
- Every file under `assets/`, `references/`, `scripts/` or `templates/` is linked from `SKILL.md`.
- Every Python file in `scripts/` starts with a PEP 723 header (`# /// script`) that lists its packages, or `[]`. Without it, `uv run` creates `.venv` and `uv.lock` in the user's project. Leave it out only for a script that must use the project's own packages.
- A fenced block of executable code needs a `deterministic-operation` comment
  naming its script. A fenced block of structured output needs an
  `output-template` comment naming its template.
- Frontmatter is spec-valid: `name` is lowercase letters and digits joined by single hyphens, at most 64 characters, and matches the directory; `user-invocable` and `disable-model-invocation` use `true` or `false` booleans; `compatibility`, if present, is a non-empty string of at most 500 characters.
- `metadata` carries `version`, `updated` (DD-Month-YYYY) and `dependencies`, a list of the skills that this skill may load. The dependency graph must stay acyclic.
- Shared standards set only `user-invocable: false`. Never add
  `disable-model-invocation: true` to them: the pair disables the skill, so an
  agent cannot preload it. Strict mode fails on the pair.
- ★ marks a skill that loads only when named. Use it only on a skill that sets
  `disable-model-invocation: true`; strict mode fails otherwise.
- No heading repeats under the same parent. Strict mode fails on a second copy,
  because a model may follow the outdated one.
- A `Dependencies` section says when each skill is needed. Strict mode fails on
  "load the following before using this skill". A review skill is loaded by the
  reviewer, not by the author of the work.
- Leave out an `Integration Points` table. The description names the owners.
- Cite current standards: RFC 9457, not RFC 7807, and OWASP Top 10:2025 names
  and numbers. To mention an old one, name its successor (`RFC 9457`) or its
  year (`A03:2021`) on the same line. When a standard changes, update the
  patterns in `ci/verify_skill_authoring.py`.
- An agent preloads the skills it always needs with `skills` in its frontmatter,
  listed in `ci/agent-boundaries.json`, and still names their
  `<copilot-home>/skills/<name>/SKILL.md` path for hosts that ignore the field.

## Routing Case

Check at least three requests that should activate the skill and two near misses
that should be handled by another skill. Record whether each routes as intended.

## Gates

From the repository root, run:

```powershell
uv run --locked python ci\verify_skill_authoring.py --skills-dir skills --strict
uv run --locked python ci\verify_skill_routing.py
```

Inspect each command's exit status and findings. The routing check is a
deterministic text-similarity proxy; it does not demonstrate host discovery or
live model behavior. Body-size and progressive-disclosure findings are
advisory even in strict mode. The repository CI runs both checks.

## Ripple When Adding or Removing a Skill

Update any existing skill catalog or count affected by the change.
