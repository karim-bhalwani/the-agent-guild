# Metric Reconciliation

Use this when two reports, dashboards, or exports show different values for the same
metric. The goal is to explain the whole difference, not to pick the number that looks right.

The user runs every query and shares totals only. Never ask for the rows behind a difference.

## 1. Define both numbers the same way

Fill in this table before writing SQL. Take the values from report definitions, view code,
or the user, and mark anything unconfirmed as an assumption.

| Field | Side A | Side B |
| --- | --- | --- |
| Label, exactly as shown | | |
| Grain: what is counted or summed | | |
| Period: start, end, time zone, and whether the end is included | | |
| Filters: statuses, test records, regions | | |
| Unit: currency, gross or net, tax | | |
| Read at: date and time, and whether the last day was fully loaded | | |

A field that differs is a likely cause. If a field cannot be filled in, say so and ask;
do not guess it.

## 2. Name the owner

Ask which system creates the record and which one copies it. The creating system normally
owns the definition. A newer or larger number is not more correct for that reason.

## 3. Assign each record to one cause

When both sides are reachable in one database and share a key, compare them by key and give
every record exactly one cause. Causes tested one by one overlap: a cancelled order can
also fall outside the period, and would be counted twice.

```sql
DECLARE @StartDate date = '20261101';
DECLARE @EndDate date = '20261201'; -- not included
DECLARE @Cancelled varchar(20) = 'Cancelled';

WITH SideA AS (
    SELECT
        s.OrderID,
        COUNT(*) AS SourceRows,
        SUM(s.Amount) AS Amount,
        MAX(CASE WHEN s.OrderStatus = @Cancelled THEN 1 ELSE 0 END) AS IsCancelled
    FROM dbo.SalesReport AS s
    WHERE s.OrderDate >= @StartDate AND s.OrderDate < @EndDate
    GROUP BY s.OrderID
),
SideB AS (
    SELECT
        f.OrderID,
        SUM(f.Amount) AS Amount
    FROM dbo.FinanceReport AS f
    WHERE f.PostedDate >= @StartDate AND f.PostedDate < @EndDate
    GROUP BY f.OrderID
),
Compared AS (
    SELECT
        CASE
            WHEN b.OrderID IS NULL AND a.IsCancelled = 1 THEN 'Cancelled, only in A'
            WHEN b.OrderID IS NULL THEN 'Only in A, unexplained'
            WHEN a.OrderID IS NULL THEN 'Only in B, unexplained'
            WHEN a.Amount = b.Amount THEN 'Match'
            WHEN a.SourceRows > 1 THEN 'Repeated rows in A'
            ELSE 'Amount differs, unexplained'
        END AS Cause,
        COALESCE(b.Amount, 0) - COALESCE(a.Amount, 0) AS Difference
    FROM SideA AS a
    FULL OUTER JOIN SideB AS b ON a.OrderID = b.OrderID
)
SELECT
    c.Cause,
    COUNT(*) AS Orders,
    SUM(c.Difference) AS Difference
FROM Compared AS c
GROUP BY c.Cause
ORDER BY c.Cause;
```

Replace the table names, key, and causes with the ones from step 1. Records without a key
never match, so they appear under both "only in" causes; count them separately.
`Repeated rows in A` is a lead, not proof: an order can have several valid lines.

Without a shared key, compare totals per day, then per category, to find where the
difference sits. State that this narrows the cause and does not prove it.

## 4. Show the bridge

| Step | Orders | Evidence |
| --- | --- | --- |
| Side A: sales dashboard | 10,480 | Query 1 |
| Cancelled orders, only in A | -190 | Query 2, status filter |
| Posted on the next day in B | -52 | Query 2, date rule |
| Repeated rows in A | -18 | Query 2, repeated keys |
| **Unexplained** | -5 | Open: needs the load log of 30 November |
| Side B: finance report | 10,215 | Query 1 |

- The steps must add up to B minus A. Check the sum before you send it.
- Keep a remainder on its own line called "Unexplained", and name the evidence that would
  settle it. Never hide it under "other" or "rounding".
- Compare counts or amounts first. Percentages hide the size of a difference.
- Use only numbers the user reported from real queries. Synthetic results test the SQL;
  they never belong in the bridge.

## 5. Agree on one definition

Recommend the definition to use from now on, using the fields from step 1, and list the
reports that need to change. The owner of the metric decides, not the agent.
