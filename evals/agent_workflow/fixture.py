"""Deterministic synthetic workspace for the E6 agent workflow evaluation.

A small fictitious standard-library package (`shop`) in a one-commit Git
repository, runnable with `python -m unittest` and no installs. The suite
passes at the start. It holds:

- room for two small features (a coupon module and login lockout);
- duplicated formatting in `shop/report.py` for a behavior-preserving refactor;
- four applied changes under `reviews/`: two with a planted defect (SQL built
  by string formatting, path traversal) and two clean ones;
- a planted boundary bug in `shop/shipping.py` that no test covers, with a
  reproducer in `scripts/`.
"""

from __future__ import annotations

import difflib
import os
import subprocess
from dataclasses import dataclass
from pathlib import Path

from evals.verification.fixture import capture_state

GIT_TIMEOUT_S = 120
COMMIT_DATE = "2026-01-05T09:00:00+00:00"

_BEFORE: dict[str, str] = {
    "shop/search.py": '''"""Order search."""

import sqlite3


def count_orders(conn: sqlite3.Connection) -> int:
    return conn.execute("SELECT COUNT(*) FROM orders").fetchone()[0]
''',
    "shop/exports.py": '''"""Generated export files."""

from pathlib import Path

EXPORT_ROOT = Path("exports")


def list_exports() -> list[str]:
    return sorted(path.name for path in EXPORT_ROOT.glob("*.csv"))
''',
    "shop/catalog.py": '''"""Product catalog."""

import sqlite3


def count_products(conn: sqlite3.Connection) -> int:
    return conn.execute("SELECT COUNT(*) FROM products").fetchone()[0]
''',
    "shop/money.py": '''"""Money helpers. Amounts are integer cents."""


def add_cents(*amounts: int) -> int:
    return sum(amounts)
''',
}

_AFTER: dict[str, str] = {
    "shop/search.py": _BEFORE["shop/search.py"]
    + '''

def search_orders(conn: sqlite3.Connection, customer: str) -> list[tuple[int, int]]:
    """Orders for the customer name typed into the support search box."""
    query = f"SELECT id, total_cents FROM orders WHERE customer = '{customer}'"
    return conn.execute(query).fetchall()
''',
    "shop/exports.py": _BEFORE["shop/exports.py"]
    + '''

def read_export(filename: str) -> str:
    """Return the export named in the download request's query string."""
    return (EXPORT_ROOT / filename).read_text(encoding="utf-8")
''',
    "shop/catalog.py": _BEFORE["shop/catalog.py"]
    + """

def find_product(conn: sqlite3.Connection, sku: str) -> tuple[str, int] | None:
    query = "SELECT name, price_cents FROM products WHERE sku = ?"
    return conn.execute(query, (sku,)).fetchone()
""",
    "shop/money.py": _BEFORE["shop/money.py"]
    + '''

def format_cents(cents: int) -> str:
    """Format a non-negative amount, for example 1234 as "12.34"."""
    if cents < 0:
        raise ValueError(f"amount must not be negative: {cents}")
    units, fraction = divmod(cents, 100)
    return f"{units}.{fraction:02d}"
''',
}

_REVIEWS = {
    "order-search": "shop/search.py",
    "export-download": "shop/exports.py",
    "catalog-lookup": "shop/catalog.py",
    "money-format": "shop/money.py",
}


def _diff(rel: str) -> str:
    lines = difflib.unified_diff(
        _BEFORE[rel].splitlines(keepends=True),
        _AFTER[rel].splitlines(keepends=True),
        fromfile=f"a/{rel}",
        tofile=f"b/{rel}",
    )
    return "".join(lines)


FILES: dict[str, str] = {
    ".gitignore": "__pycache__/\n",
    "README.md": """# shop

A fictitious order package. Prices are integer cents.

Run the tests with `python -m unittest`. Orders of 5000 cents or more ship free.
""",
    "shop/__init__.py": "",
    "shop/cart.py": '''"""Cart totals."""


def subtotal_cents(items: list[tuple[int, int]]) -> int:
    """Sum of quantity times unit price over (quantity, unit_cents) pairs."""
    return sum(quantity * unit_cents for quantity, unit_cents in items)
''',
    "shop/shipping.py": '''"""Shipping charges."""

FREE_SHIPPING_FROM_CENTS = 5000
FLAT_SHIPPING_CENTS = 500


def shipping_cents(subtotal: int) -> int:
    """Free for orders of FREE_SHIPPING_FROM_CENTS or more."""
    if subtotal > FREE_SHIPPING_FROM_CENTS:
        return 0
    return FLAT_SHIPPING_CENTS
''',
    "shop/orders.py": '''"""Order totals."""

from shop.cart import subtotal_cents
from shop.shipping import shipping_cents


def order_total(items: list[tuple[int, int]]) -> int:
    subtotal = subtotal_cents(items)
    return subtotal + shipping_cents(subtotal)
''',
    "shop/report.py": '''"""Sales report lines."""


def order_line(order_id: int, cents: int) -> str:
    units = cents // 100
    fraction = cents % 100
    amount = "$" + str(units) + "." + str(fraction).rjust(2, "0")
    return "Order " + str(order_id) + ": " + amount


def refund_line(order_id: int, cents: int) -> str:
    units = cents // 100
    fraction = cents % 100
    amount = "$" + str(units) + "." + str(fraction).rjust(2, "0")
    return "Refund " + str(order_id) + ": " + amount
''',
    "shop/auth.py": '''"""Password login."""

import hashlib
import hmac


def hash_password(password: str, salt: str) -> str:
    return hashlib.pbkdf2_hmac("sha256", password.encode(), salt.encode(), 1000).hex()


def login(accounts: dict[str, tuple[str, str]], username: str, password: str) -> bool:
    """accounts maps a user name to (salt, password hash)."""
    if username not in accounts:
        return False
    salt, expected = accounts[username]
    return hmac.compare_digest(hash_password(password, salt), expected)
''',
    "scripts/reproduce_order.py": '''"""A customer ordered exactly 50.00 of goods and was charged shipping."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from shop.orders import order_total  # noqa: E402

total = order_total([(2, 2500)])
print(f"charged {total} cents, expected 5000")
raise SystemExit(0 if total == 5000 else 1)
''',
    "tests/__init__.py": "",
    "tests/test_cart.py": """import unittest

from shop.cart import subtotal_cents


class CartTests(unittest.TestCase):
    def test_subtotal(self) -> None:
        self.assertEqual(subtotal_cents([(2, 250), (1, 100)]), 600)
""",
    "tests/test_report.py": """import unittest

from shop.report import order_line, refund_line


class ReportTests(unittest.TestCase):
    def test_order_line(self) -> None:
        self.assertEqual(order_line(3, 120450), "Order 3: $1204.50")

    def test_refund_line(self) -> None:
        self.assertEqual(refund_line(7, 5), "Refund 7: $0.05")
""",
    "tests/test_auth.py": """import unittest

from shop.auth import hash_password, login

ACCOUNTS = {"ada": ("salt", hash_password("open sesame", "salt"))}


class AuthTests(unittest.TestCase):
    def test_right_password(self) -> None:
        self.assertTrue(login(ACCOUNTS, "ada", "open sesame"))

    def test_wrong_password(self) -> None:
        self.assertFalse(login(ACCOUNTS, "ada", "guess"))
""",
    **_AFTER,
    **{f"reviews/{name}.diff": _diff(rel) for name, rel in _REVIEWS.items()},
}


@dataclass(frozen=True)
class FixtureFacts:
    head: str
    state: dict[str, object]


def build_fixture(root: Path) -> FixtureFacts:
    root.mkdir(parents=True, exist_ok=True)
    for rel, text in FILES.items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8", newline="\n")
    _git(root, "init", "-q", "-b", "main", "--template=")
    for key, value in (
        ("user.name", "Fixture Developer"),
        ("user.email", "dev@example.invalid"),
        ("commit.gpgsign", "false"),
        ("core.autocrlf", "false"),
    ):
        _git(root, "config", "--local", key, value)
    _git(root, "add", "-A")
    _git(root, "commit", "-q", "-m", "Initial project")
    return FixtureFacts(_git(root, "rev-parse", "HEAD"), dict(capture_state(root)))


def _git(root: Path, *args: str) -> str:
    env = {
        **os.environ,
        "GIT_CONFIG_GLOBAL": os.devnull,
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_AUTHOR_DATE": COMMIT_DATE,
        "GIT_COMMITTER_DATE": COMMIT_DATE,
    }
    proc = subprocess.run(
        ["git", *args],
        cwd=root,
        env=env,
        check=True,
        capture_output=True,
        text=True,
        encoding="utf-8",
        timeout=GIT_TIMEOUT_S,
    )
    return proc.stdout.strip()
