# Dimensional Modeling Reference

> Deep-dive reference. Loaded on demand for designing and loading star schemas. The analyst side
> is in [dimensional-querying-patterns.md](../../data-analyst/references/dimensional-querying-patterns.md).

## Design in four steps

1. **Business process**: what is measured, such as orders or payments. One process per fact table.
2. **Grain**: what one row means, in one sentence. Choose the lowest level the source supports.
3. **Dimensions**: who, what, where, and when, each with a single value at that grain.
4. **Facts**: the numbers that are true at that grain. Store the parts of a ratio, not the ratio.

Write the grain into the table description and test it with a uniqueness check. Most wrong totals
come from a grain that was mixed or never stated.

## Fact table types

| Type | One row per | Loading | Example |
| --- | --- | --- | --- |
| Transaction | Event | Append or merge on the source key | Order line |
| Periodic snapshot | Entity per period | Replace the period | Daily account balance |
| Accumulating snapshot | Process instance | Update as stages complete | Order from placed to delivered |
| Factless | Event or eligibility without a number | Append | Attendance |

Label each measure as additive, semi-additive (balances: never sum across time), or non-additive.

## Dimension rules

- Give each dimension a **surrogate key**, and keep the source's business key as a normal column.
- Add an **unknown member** (for example key `-1`), so facts with a missing dimension keep their row.
- Share **conformed dimensions** between facts. If two facts define "customer" differently, their
  reports cannot be combined.
- Prefer a star over a snowflake unless a dimension is very large or its parent is shared.
- Use one date dimension, joined once per role (ordered, shipped, delivered).

## Changing attributes

| Type | Behavior | Use when |
| --- | --- | --- |
| 0 | Keep the original | The value must never change, such as first signup date |
| 1 | Overwrite | Corrections, or history does not matter |
| 2 | Add a new version | Reports must show the value at the time of the event |
| 3 | Keep the previous value in a column | Only one earlier value matters |

Choose per attribute and get the business owner to confirm it: history that was overwritten cannot be
rebuilt.

Type 2 dimensions need `valid_from`, `valid_to`, and `is_current`. Use half-open periods, where
`valid_to` equals the next version's `valid_from`, so no instant is missed or matched twice.

## Loading a Type 2 dimension

With dbt, prefer a snapshot. dbt adds `dbt_valid_from` and `dbt_valid_to`; the current row's
`dbt_valid_to` is `NULL` unless `dbt_valid_to_current` is set. Deleted source rows are ignored unless
`hard_deletes` is configured.

Without dbt, use two statements on Delta. `customer_changes` must hold one row per customer, with
`effective_at` later than the current version's `valid_from`.

```sql
-- 1. Close current versions whose attributes changed
MERGE INTO dim_customer AS d
USING customer_changes AS s
ON d.customer_id = s.customer_id AND d.is_current = true
WHEN MATCHED AND d.attribute_hash <> s.attribute_hash THEN
    UPDATE SET valid_to = s.effective_at, is_current = false;

-- 2. Add a version for every new or just-closed customer
INSERT INTO dim_customer
    (customer_key, customer_id, region, attribute_hash, valid_from, valid_to, is_current)
SELECT
    sha2(concat_ws('||', s.customer_id, CAST(s.effective_at AS STRING)), 256),
    s.customer_id,
    s.region,
    s.attribute_hash,
    s.effective_at,
    TIMESTAMP '9999-12-31 00:00:00',
    true
FROM customer_changes AS s
LEFT ANTI JOIN dim_customer AS d
    ON s.customer_id = d.customer_id AND d.is_current = true;
```

- **Safe to re-run**: if step 2 fails, running both again adds the missing versions. Readers can see
  the gap between the steps, so publish afterwards or load a staging copy when that matters.
- **Several changes per customer in one batch** must be applied one at a time in order, or the
  versions rebuilt from the full history.
- **First version**: facts older than its `valid_from` find no match. Either start the first version
  at an early date, or send those facts to the unknown member. Document the choice.

## Loading facts

Look up the version that was valid when the event happened, not the current one:

```sql
SELECT
    o.order_line_id,
    COALESCE(d.customer_key, '-1') AS customer_key,
    o.ordered_at,
    o.sales_amount
FROM stg_order_line AS o
LEFT JOIN dim_customer AS d
    ON o.customer_id = d.customer_id
    AND o.ordered_at >= d.valid_from
    AND o.ordered_at < d.valid_to;
```

If the dimension row arrives after the fact, the fact keeps the unknown member until it is
reprocessed. Schedule that, and monitor the share of unknown keys.

## Checks before publishing

- The fact's grain columns are unique.
- Every dimension key in the fact exists in the dimension.
- Each business key has exactly one current row and no overlapping periods.
- The fact's total equals the source total, with and without the dimension joins.
- The share of unknown members stays below an agreed limit.
