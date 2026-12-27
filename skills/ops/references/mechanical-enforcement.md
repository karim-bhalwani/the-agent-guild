# Mechanical Enforcement Templates

> Copy-ready configuration snippets for setting up mechanical enforcement in a target project. Load this reference when setting up a new project or promoting a behavioral rule to a mechanical check.

## Pre-commit Hooks

Install in the target project:

```bash
pip install pre-commit
pre-commit install   # activates hooks in .git/hooks/
```

### Base Configuration

```yaml
# .pre-commit-config.yaml
repos:
  # Code quality (Python)
  - repo: https://github.com/astral-sh/ruff-pre-commit
    rev: v0.9.0
    hooks:
      - id: ruff
        args: [--fix]
      - id: ruff-format

  # Type checking
  - repo: https://github.com/pre-commit/mirrors-mypy
    rev: v1.14.0
    hooks:
      - id: mypy
        additional_dependencies: [pydantic]

  # Secret detection
  - repo: https://github.com/gitleaks/gitleaks
    rev: v8.21.0
    hooks:
      - id: gitleaks
```

### Custom Structural Hooks

Add these under `repo: local` for project-specific enforcement. Every error message starts with `REMEDIATION:` so agents know the fix.

```yaml
  - repo: local
    hooks:
      # Construct must exist
      - id: construct-exists
        name: Construct exists
        entry: python -c "from pathlib import Path; assert Path('.copilot/context/PROJECT_CONTEXT.md').exists(), 'REMEDIATION - Run brownfield-discovery or greenfield-interview to create .copilot/context/PROJECT_CONTEXT.md'"
        language: system
        pass_filenames: false
        always_run: true

      # TDD anti-gaming: no unconditional skips in the test suite
      - id: no-unconditional-skips
        name: No unconditional test skips
        entry: python -c "
import sys, re, pathlib
violations = []
for f in pathlib.Path('tests').rglob('*.py'):
    for i, line in enumerate(f.read_text().splitlines(), 1):
        if re.search(r'@pytest\.mark\.skip\b|pytest\.skip\(', line):
            violations.append(f'{f}:{i}')
if violations:
    print('UNCONDITIONAL TEST SKIP')
    print('REMEDIATION - Skipping a test to reach Green violates tdd-standards anti-gaming rules. Fix the code or use skipif with a documented environment reason:')
    print('\n'.join(violations))
    sys.exit(1)
"
        language: system
        pass_filenames: false
        types: [python]

      # Spec must exist on feature branches
      - id: spec-before-code
        name: Spec exists for feature branches
        entry: python -c "
import subprocess, sys, pathlib
branch = subprocess.check_output(['git', 'branch', '--show-current']).decode().strip()
if branch.startswith(('feature/', 'feat/')):
    if not list(pathlib.Path('.copilot/specs').glob('*.md')):
        print(f'SPEC MISSING on branch {branch}')
        print('REMEDIATION - Select @architect to create a spec at .copilot/specs/ before implementing.')
        sys.exit(1)
"
        language: system
        pass_filenames: false
        always_run: true

      # Agent-legible error messages (wire to scripts/lint_agent_legible_errors.py)
      - id: agent-legible-errors
        name: Error messages contain remediation hints
        entry: python tools/lint_agent_legible_errors.py src/
        language: system
        pass_filenames: false
        types: [python]
```

## Ruff Configuration

Add to the target project's `pyproject.toml`. Adapt rule selection to the project's language and framework.

```toml
[tool.ruff]
target-version = "py312"
line-length = 120

[tool.ruff.lint]
select = [
    "E", "W",   # pycodestyle
    "F",         # pyflakes
    "I",         # isort
    "N",         # pep8-naming
    "UP",        # pyupgrade
    "S",         # bandit (security)
    "B",         # bugbear
    "A",         # builtins shadowing
    "T20",       # no print() in production code
    "SIM",       # simplify
    "RUF",       # ruff-specific
]

[tool.ruff.lint.per-file-ignores]
"tests/**" = ["S101"]
"scripts/**" = ["T20"]
```

## GitHub Actions Enforcement Workflow

Runs on every PR as a safety net for anything pre-commit missed.

```yaml
# .github/workflows/tag-enforcement.yml
name: TAG Enforcement

on:
  pull_request:
    branches: [main]
  push:
    branches: [main]

jobs:
  structural-checks:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1  # v7.0.1
        with:
          fetch-depth: 0

      - name: Construct freshness
        run: |
          CONSTRUCT=".copilot/context/PROJECT_CONTEXT.md"
          if [ ! -f "$CONSTRUCT" ]; then
            echo "::error::Construct missing. REMEDIATION: Run brownfield-discovery or greenfield-interview."
            exit 1
          fi
          CONSTRUCT_MOD=$(git log -1 --format="%ct" -- "$CONSTRUCT" 2>/dev/null || echo 0)
          NEWEST_SRC=$(git log -1 --format="%ct" -- "src/" 2>/dev/null || echo 0)
          if [ "$NEWEST_SRC" -gt "$CONSTRUCT_MOD" ]; then
            echo "::warning::Construct is older than latest source changes. Run the context-engineer retrospective workflow to update context."
          fi

      - name: Doc freshness
        run: |
          CHANGED=$(git diff --name-only origin/main...HEAD 2>/dev/null || echo "")
          SRC_CHANGED=$(echo "$CHANGED" | grep -c "^src/" || true)
          DOC_CHANGED=$(echo "$CHANGED" | grep -c "^docs/\|^README\|^\.copilot/context/" || true)
          if [ "$SRC_CHANGED" -gt 5 ] && [ "$DOC_CHANGED" -eq 0 ]; then
            echo "::warning::$SRC_CHANGED source files changed but no docs updated. Consider updating docs/ or PROJECT_CONTEXT.md."
          fi

      - name: No unconditional test skips
        run: |
          if grep -rnE "@pytest\.mark\.skip\b|pytest\.skip\(" tests/ --include="*.py" 2>/dev/null; then
            echo "::error::Unconditional test skip found. REMEDIATION: tdd-standards forbids skipping tests to reach Green. Fix the code or use skipif with a documented reason."
            exit 1
          fi

  code-quality:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1  # v7.0.1
      - uses: actions/setup-python@a26af69be951a213d495a4c3e4e4022e16d87065  # v5.6.0
        with:
          python-version: "3.12"
      - run: pip install ruff mypy
      - name: Lint
        run: ruff check . --output-format=github
      - name: Format check
        run: ruff format --check .
      - name: Type check
        run: mypy src/ --ignore-missing-imports
```


