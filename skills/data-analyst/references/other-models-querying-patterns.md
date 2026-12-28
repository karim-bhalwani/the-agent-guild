# Querying Normalized, Wide, and Temporal Tables

> Deep-dive reference. Loaded on demand when the database is neither a star schema nor a Data Vault.

## Normalized models

Typical of source applications and of enterprise warehouses that keep a normalized (Inmon-style)
core. If reporting marts exist on top, prefer them.

1. **Find the join path** from foreign keys. When none are declared, propose joins from matching
   names and types, mark them as assumptions, and check that the parent key is unique.
2. **Aggregate at the right level.** Joining a header to its lines repeats the header.

```sql
WITH line_totals AS (
    SELECT l.order_id, SUM(l.line_amount) AS line_amount
    FROM dbo.order_line AS l
    GROUP BY l.order_id
)
SELECT
    o.customer_id,
    SUM(o.shipping_amount) AS shipping_amount,
    SUM(t.line_amount) AS line_amount
FROM dbo.customer_order AS o
LEFT JOIN line_totals AS t ON o.order_id = t.order_id
GROUP BY o.customer_id
ORDER BY o.customer_id;
```

- **Junction tables** hold many-to-many relationships and multiply rows. To filter by a related
  table without repeating rows, use `EXISTS`.
- **Status and soft-delete columns** define the population. Ask whether cancelled, test, or
  deleted rows count.
- **Codes** need their lookup table. Use `LEFT JOIN` so an unknown code does not drop the row.
- **History** may be missing: many applications overwrite values. Say so when the question needs
  the past, instead of presenting today's value as history.

## Wide tables

Also called flat, denormalized, or "one big table". There are few joins, but values that belong
to a higher level repeat on every row.

- Identify the grain first, then the level each measure belongs to.
- Reduce repeated values to one row per entity before summing. Never use `SUM(DISTINCT ...)` for
  this: it merges different orders that happen to have the same amount.

```sql
WITH orders AS (
    SELECT w.order_id, MAX(w.order_total) AS order_total
    FROM dbo.sales_wide AS w
    GROUP BY w.order_id
)
SELECT
    COUNT(*) AS order_count,
    SUM(o.order_total) AS order_total
FROM orders AS o;
```

Confirm that `order_total` really is the same on every row of an order before relying on `MAX`.

## System-versioned temporal tables

SQL Server and Azure SQL keep old row versions automatically. Without `FOR SYSTEM_TIME`, a query
returns current rows only.

| Clause | Returns |
| --- | --- |
| `AS OF @t` | The version valid at `@t` |
| `FROM @a TO @b` | Versions active between the two, excluding any that started exactly at `@b` |
| `BETWEEN @a AND @b` | The same, including versions that started exactly at `@b` |
| `CONTAINED IN (@a, @b)` | Versions that both started and ended within the range |
| `ALL` | Every current and historical version |

```sql
DECLARE @AsOfUtc datetime2(7) = '2026-06-30T23:59:59';

SELECT p.product_id, p.list_price
FROM dbo.product FOR SYSTEM_TIME AS OF @AsOfUtc AS p;
```

- Period columns are in UTC. Convert the user's local time before filtering.
- They record when the row changed in the database, not when the change took effect in the
  business.
- Range clauses return several versions per row. Do not sum them as if they were separate records.

## Bronze, silver, and gold layers

These are layers, not a model. Query gold for reporting, then check which model its tables follow.
Go down to silver or bronze only when gold cannot answer, and state that the numbers may differ.
