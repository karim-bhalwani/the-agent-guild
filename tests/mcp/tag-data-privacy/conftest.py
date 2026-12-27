import sqlite3
from pathlib import Path

import pytest


@pytest.fixture
def sqlite_database(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    path = tmp_path / "customers.sqlite"
    connection = sqlite3.connect(path)
    connection.executescript(
        """
        CREATE TABLE customers (
            customer_id INTEGER PRIMARY KEY,
            full_name TEXT,
            email TEXT,
            national_id TEXT,
            region TEXT DEFAULT 'CANARY-7f3a-default'
        );
        CREATE TABLE orders (
            order_id INTEGER PRIMARY KEY,
            customer_id INTEGER REFERENCES customers(customer_id),
            amount REAL,
            order_date TEXT
        );
        CREATE VIEW v_orders AS
            SELECT orders.order_id, orders.customer_id, orders.amount, orders.order_date
            FROM orders
            JOIN customers ON customers.customer_id = orders.customer_id
            WHERE customers.region <> 'CANARY-7f3a-view';
        CREATE INDEX idx_orders_customer ON orders(customer_id);
        """
    )
    connection.executemany(
        "INSERT INTO customers (customer_id, full_name, email, national_id) VALUES (?, ?, ?, ?)",
        [
            (
                customer_id,
                f"CANARY-7f3a-person-{customer_id}",
                f"CANARY-7f3a-{customer_id}@example.test",
                f"CANARY-7f3a-id-{customer_id}",
            )
            for customer_id in range(1, 21)
        ],
    )
    connection.executemany(
        "INSERT INTO orders (order_id, customer_id, amount, order_date) VALUES (?, ?, ?, ?)",
        [(order_id, ((order_id - 1) % 20) + 1, order_id * 12.5, "2026-01-01") for order_id in range(1, 51)],
    )
    connection.commit()
    connection.close()
    monkeypatch.setenv("TAG_DP_LOCAL_SQLITE", str(path))
    return path
