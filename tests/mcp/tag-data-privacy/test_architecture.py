import ast
import sys
from pathlib import Path


DOMAIN_DIRECTORY = Path(__file__).parents[3] / "mcp" / "tag-data-privacy" / "src" / "tag_data_privacy" / "domain"
EXPECTED_DOMAIN_FILES = {
    "__init__.py",
    "config.py",
    "errors.py",
    "models.py",
    "ports.py",
    "rowcount.py",
    "pii_rules.py",
    "extract_check.py",
    "synthetic.py",
}
FORBIDDEN_IMPORTS = {"sqlite3", "pyodbc", "mcp", "adapters"}


def imported_modules(tree):
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            yield from (alias.name for alias in node.names)
        elif isinstance(node, ast.ImportFrom):
            if node.level == 1:
                yield "tag_data_privacy.domain"
            elif node.level:
                yield f"relative:{node.level}:{node.module}"
            elif node.module is not None:
                yield node.module


def test_ac_mcp_12_domain_files_use_only_stdlib_and_domain_imports():
    files = sorted(DOMAIN_DIRECTORY.glob("*.py"))

    assert EXPECTED_DOMAIN_FILES.issubset({path.name for path in files})
    violations = []
    for path in files:
        tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
        for module in imported_modules(tree):
            root = module.split(".", maxsplit=1)[0]
            if module.startswith("tag_data_privacy.domain"):
                continue
            if root in FORBIDDEN_IMPORTS or root not in sys.stdlib_module_names:
                violations.append(f"{path.name}: {module}")

    assert violations == []
