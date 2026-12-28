# Dimensional Querying Patterns

> Deep-dive reference. Loaded on demand for star and snowflake schemas, including reporting marts
> built on top of another model.

The examples use made-up tables: `mart.fct_sales`, `mart.fct_returns`,
`mart.fct_account_balance`, `mart.dim_customer`, and `mart.dim_date`. Replace the names and the
current-row rule with your own; see [warehouse-conventions.md](./warehouse-conventions.md).

## Before you join

1. **State the grain** of each fact table: what one row represents. Confirm it with the primary
   key or a count, not the table name.
2. **Find each dimension's history type.** Type 1 overwrites, so there is one row per customer.
   Type 2 keeps history, so there are several rows per customer, each with its own surrogate key.
3. **Classify each measure** with the table below before using `SUM`.

| Measure | Example | Safe aggregation |
| --- | --- | --- |
| Additive | Sales amount, quantity | `SUM` across any dimension |
| Semi-additive | Account balance, stock on hand | `SUM` across accounts on one date; never across dates |
| Non-additive | Unit price, margin percent, ratio | Recalculate from its parts: `SUM(x) / SUM(y)` |

## Type 2 history: as it was, or as it is now

A fact row normally stores the surrogate key of the dimension version that applied at the time.
Decide which question is being asked, and say which one you answered.

**As it was**: sales by the region the customer had when the sale happened. Join on the
surrogate key and nothing else.

```sql
SELECT
    c.region,
    SUM(s.sales_amount) AS sales_amount
FROM mart.fct_sales AS s
INNER JOIN mart.dim_customer AS c ON s.customer_key = c.customer_key
GROUP BY c.region
ORDER BY c.region;
```

**As it is now**: all sales by the customer's region today. Go through the business key to
reach the current version.

```sql
DECLARE @IsCurrent bit = 1;

SELECT
    current_customer.region,
    SUM(s.sales_amount) AS sales_amount
FROM mart.fct_sales AS s
INNER JOIN mart.dim_customer AS sold_to ON s.customer_key = sold_to.customer_key
INNER JOIN mart.dim_customer AS current_customer
    ON sold_to.customer_id = current_customer.customer_id
    AND current_customer.is_current = @IsCurrent
GROUP BY current_customer.region
ORDER BY current_customer.region;
```

> **Never add `is_current = 1` to the surrogate-key join.** It drops every sale linked to an older
> customer version, so totals come out too low without an error.

**As of a chosen date**: replace the current-row condition with a date range. Use `>=` on
`valid_to` instead if this warehouse includes the end date, and handle `NULL` if open rows use it.

```sql
DECLARE @AsOfDate date = '20260630';

SELECT
    c.customer_id,
    c.region
FROM mart.dim_customer AS c
WHERE c.valid_from <= @AsOfDate
    AND c.valid_to > @AsOfDate;
```

To count customers, use `COUNT(DISTINCT customer_id)`. Counting `customer_key` counts versions.

## Balances and other snapshots

For a period total, take the last snapshot in each period, then sum across accounts.

```sql
WITH last_snapshot AS (
    SELECT
        d.calendar_year,
        d.calendar_month,
        MAX(b.date_key) AS date_key
    FROM mart.fct_account_balance AS b
    INNER JOIN mart.dim_date AS d ON b.date_key = d.date_key
    GROUP BY d.calendar_year, d.calendar_month
)
SELECT
    l.calendar_year,
    l.calendar_month,
    SUM(b.balance_amount) AS closing_balance
FROM last_snapshot AS l
INNER JOIN mart.fct_account_balance AS b ON l.date_key = b.date_key
GROUP BY l.calendar_year, l.calendar_month
ORDER BY l.calendar_year, l.calendar_month;
```

This assumes every account has a row on every snapshot date. If rows are written only when a
balance changes, find the last row per account instead.

## Combining two fact tables

Never join two fact tables directly: each sale repeats for every matching return. Aggregate each
one to the shared grain first, then join the results.

```sql
WITH sales AS (
    SELECT s.date_key, SUM(s.sales_amount) AS sales_amount
    FROM mart.fct_sales AS s
    GROUP BY s.date_key
),
returned AS (
    SELECT r.date_key, SUM(r.return_amount) AS return_amount
    FROM mart.fct_returns AS r
    GROUP BY r.date_key
)
SELECT
    COALESCE(s.date_key, r.date_key) AS date_key,
    COALESCE(s.sales_amount, 0) AS sales_amount,
    COALESCE(r.return_amount, 0) AS return_amount
FROM sales AS s
FULL OUTER JOIN returned AS r ON s.date_key = r.date_key
ORDER BY COALESCE(s.date_key, r.date_key);
```

This works only for dimensions that both facts share with the same meaning.

## Other structures

- **Several dates on one fact** (ordered, shipped, delivered): join `dim_date` once per role with
  a different alias, and say which date the report uses.
- **Many-to-many bridge** (joint account holders): each fact row repeats per holder. Multiply by
  the bridge's weighting factor if there is one. Otherwise report the total separately and say
  that the rows overlap.
- **Snowflake**: follow the keys from the dimension to its parent tables. This does not change
  the grain when each join is many-to-one.
- **Fact without measures** (attendance, eligibility): count rows, or distinct entities.
- **Accumulating snapshot** (one row per order, with a date per stage): stages not reached hold a
  placeholder or `NULL`. Exclude them from durations.
- **Unknown member** (key `-1` or `0`): keep it in totals and label it. Dropping it makes the
  report disagree with the source.

## Check the total

Compare the total with and without the dimension joins. A lower total means rows were dropped; a
higher one means they were repeated.

```sql
SELECT
    (SELECT SUM(s.sales_amount) FROM mart.fct_sales AS s) AS fact_total,
    (
        SELECT SUM(s.sales_amount)
        FROM mart.fct_sales AS s
        INNER JOIN mart.dim_customer AS c ON s.customer_key = c.customer_key
    ) AS joined_total;
```
