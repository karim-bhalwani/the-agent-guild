# Data Vault Querying Patterns

> Deep-dive reference. Loaded on demand for writing Data Vault queries. For layers, entity types, and
> columns, see [data-vault-navigation.md](./data-vault-navigation.md).

The examples use made-up customer and order tables with standard column names. Before reusing one,
establish the version column, current-row rule, and placeholder rows from
[warehouse-conventions.md](./warehouse-conventions.md):

- **Version column**: `load_date` here. If the conventions name a business or reporting date for
  current and as-of queries, use that instead and keep `load_date` as the tie-breaker.
- **Placeholder ("ghost") rows**: excluded here by the all-zero hash key. Remove the filter if the
  warehouse has none.
- **End-dated satellites**: if the warehouse maintains a reliable end date, filter on it instead of
  using `ROW_NUMBER`.

## Choose a pattern

1. A reporting mart answers the question: use
   [dimensional-querying-patterns.md](./dimensional-querying-patterns.md).
2. A PIT or bridge table covers the entities: use it.
3. Otherwise join hubs, links, and satellites as below.

## Current state

```sql
DECLARE @GhostKey binary(32) = 0x0000000000000000000000000000000000000000000000000000000000000000;

WITH latest_details AS (
    SELECT
        s.customer_hk,
        s.first_name,
        s.last_name,
        s.load_date,
        ROW_NUMBER() OVER (PARTITION BY s.customer_hk ORDER BY s.load_date DESC) AS rn
    FROM raw_vault.sat_customer_details AS s
    WHERE s.customer_hk <> @GhostKey
)
SELECT
    h.customer_id,
    d.first_name,
    d.last_name,
    d.load_date AS last_changed
FROM raw_vault.hub_customer AS h
INNER JOIN latest_details AS d ON h.customer_hk = d.customer_hk AND d.rn = 1;
```

For several satellites on one hub, write one CTE per satellite and `LEFT JOIN` each on
`rn = 1`. Joining unfiltered satellites to each other multiplies their versions.

## As of a date

Filter before ranking, so the latest version up to that date wins:

```sql
DECLARE @AsOfDate datetime2(7) = '2026-06-30T23:59:59';
DECLARE @GhostKey binary(32) = 0x0000000000000000000000000000000000000000000000000000000000000000;

WITH as_of_details AS (
    SELECT
        s.customer_hk,
        s.first_name,
        s.last_name,
        ROW_NUMBER() OVER (PARTITION BY s.customer_hk ORDER BY s.load_date DESC) AS rn
    FROM raw_vault.sat_customer_details AS s
    WHERE s.load_date <= @AsOfDate
        AND s.customer_hk <> @GhostKey
)
SELECT h.customer_id, d.first_name, d.last_name
FROM raw_vault.hub_customer AS h
INNER JOIN as_of_details AS d ON h.customer_hk = d.customer_hk AND d.rn = 1;
```

With `load_date`, this shows what the warehouse knew on that date. With a business date, it shows
what was true on that date. State which one the query answers.

## Change history

```sql
DECLARE @GhostKey binary(32) = 0x0000000000000000000000000000000000000000000000000000000000000000;

SELECT
    h.customer_id,
    s.first_name,
    s.last_name,
    s.load_date,
    s.record_source
FROM raw_vault.hub_customer AS h
INNER JOIN raw_vault.sat_customer_details AS s ON h.customer_hk = s.customer_hk
WHERE h.customer_hk <> @GhostKey
ORDER BY h.customer_id, s.load_date;
```

## Relationships

A link says that a relationship was seen at some time, not that it is still active.

```sql
WITH latest_order AS (
    SELECT
        s.order_hk,
        s.order_status,
        s.order_total,
        ROW_NUMBER() OVER (PARTITION BY s.order_hk ORDER BY s.load_date DESC) AS rn
    FROM raw_vault.sat_order_details AS s
)
SELECT
    hc.customer_id,
    ho.order_id,
    o.order_status,
    o.order_total
FROM raw_vault.link_customer_order AS l
INNER JOIN raw_vault.hub_customer AS hc ON l.customer_hk = hc.customer_hk
INNER JOIN raw_vault.hub_order AS ho ON l.order_hk = ho.order_hk
LEFT JOIN latest_order AS o ON ho.order_hk = o.order_hk AND o.rn = 1;
```

## Active relationships (effectivity satellite)

An effectivity satellite belongs to a **link**, never a hub. This example is for insert-only loading:
closing a relationship adds a new row instead of updating the old one.

```sql
DECLARE @AsOfDate datetime2(7) = '2026-06-30T23:59:59';

WITH latest_load AS (
    SELECT
        e.customer_plan_hk,
        e.effective_from,
        e.effective_to,
        RANK() OVER (PARTITION BY e.customer_plan_hk ORDER BY e.load_date DESC) AS load_rank
    FROM raw_vault.eff_sat_customer_plan AS e
    WHERE e.load_date <= @AsOfDate
)
SELECT
    hc.customer_id,
    hp.plan_id,
    e.effective_from,
    e.effective_to
FROM latest_load AS e
INNER JOIN raw_vault.link_customer_plan AS l ON e.customer_plan_hk = l.customer_plan_hk
INNER JOIN raw_vault.hub_customer AS hc ON l.customer_hk = hc.customer_hk
INNER JOIN raw_vault.hub_plan AS hp ON l.plan_hk = hp.plan_hk
WHERE e.load_rank = 1
    AND e.effective_from <= @AsOfDate
    AND e.effective_to > @AsOfDate;
```

- `RANK` keeps every row of the latest load, because one load can write both a closed and a
  reopened period.
- Use `effective_to >= @AsOfDate` if this warehouse includes the end date, and handle `NULL` if
  open rows use it.
- If the vault updates end dates in place, skip the ranking and filter on the dates.

## PIT table

A point-in-time table stores, for each snapshot, which satellite version applied.

```sql
DECLARE @SnapshotDate date = '20260630';

SELECT
    h.customer_id,
    d.first_name,
    d.last_name,
    a.city
FROM business_vault.pit_customer AS p
INNER JOIN raw_vault.hub_customer AS h ON p.customer_hk = h.customer_hk
LEFT JOIN raw_vault.sat_customer_details AS d
    ON p.details_hk = d.customer_hk
    AND p.details_load_date = d.load_date
LEFT JOIN raw_vault.sat_customer_address AS a
    ON p.address_hk = a.customer_hk
    AND p.address_load_date = a.load_date
WHERE p.snapshot_date = @SnapshotDate;
```

Keep satellite conditions out of the `WHERE` clause. There they turn the `LEFT JOIN` into an inner
join and drop customers who have no details yet. PIT tables often point such customers to a ghost row
on purpose, and it returns empty attributes.

## Bridge table

```sql
WITH latest_amounts AS (
    SELECT
        s.order_product_hk,
        s.quantity,
        s.unit_price,
        ROW_NUMBER() OVER (PARTITION BY s.order_product_hk ORDER BY s.load_date DESC) AS rn
    FROM raw_vault.sat_order_product AS s
)
SELECT
    hc.customer_id,
    hp.product_id,
    SUM(a.quantity * a.unit_price) AS sales_amount
FROM business_vault.bridge_customer_order_product AS b
INNER JOIN raw_vault.hub_customer AS hc ON b.customer_hk = hc.customer_hk
INNER JOIN raw_vault.hub_product AS hp ON b.product_hk = hp.product_hk
LEFT JOIN latest_amounts AS a ON b.order_product_hk = a.order_product_hk AND a.rn = 1
GROUP BY hc.customer_id, hp.product_id;
```

If the bridge holds snapshots, filter on one snapshot date first.

## Common mistakes

| Mistake | Do this instead |
| --- | --- |
| Joining a satellite without choosing a version | Rank or filter to one version per hash key |
| Joining an effectivity satellite to a hub | Join it to its parent link |
| Treating a link as an active relationship | Check the effectivity satellite or status |
| Assuming which date orders the versions | Establish it from the warehouse conventions |
| Joining on business keys inside the vault | Join on hash keys; show business keys in the output |
| Ranking satellites when a PIT table exists | Use the PIT table's keys and dates |
| Querying the raw vault when a mart answers the question | Use the mart |
