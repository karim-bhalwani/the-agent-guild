---
name: "SQL Coding Standards"
description: "T-SQL conventions for Azure SQL and SQL Server: CTEs, aliasing, correctness, indexing, injection prevention, transactions, idempotent migrations, and least privilege."
applyTo: "**/*.sql"
version: "2.0.3"
updated: "29-December-2026"
---

# SQL Coding Standards

**Version:** 2.0.3 | **Updated:** 29-December-2026

These rules target T-SQL (Azure SQL and SQL Server). For other dialects (PostgreSQL, SQLite, Spark SQL, dbt models), follow the project's conventions and linter.

## SQL Style

- Follow the repo's SQL formatter or SQLFluff config when present; otherwise uppercase keywords and use `AS` for aliases.
- Prefer CTEs (`WITH` clauses) over nested subqueries for readability and debuggability. This preference applies to subqueries in `FROM` clauses. Correlated subqueries in `SELECT` lists or `WHERE EXISTS`/`IN` clauses are acceptable when a CTE rewrite would not improve clarity.
- In multi-table queries, alias every table and qualify every column reference with its table alias. In single-table queries, aliases and column qualification are optional. In all queries, qualify table references with the schema prefix (e.g., `dbo.TableName`).

## Correctness Rules

- **`IS NULL` / `IS NOT NULL`**: never `= NULL` or `<> NULL`. NULL comparisons with `=` always return `UNKNOWN`, silently dropping rows.
- **`NOT EXISTS` over `NOT IN`** when the subquery column is nullable: one NULL makes `NOT IN` return no rows.
- **Date types and literals**: prefer `date` and `datetime2` (not `datetime`) for new columns. Write `datetime` literals as `'YYYYMMDD'` or `'YYYY-MM-DDThh:mm:ss'`; `'YYYY-MM-DD'` is language-safe only for `date`, `datetime2`, and `datetimeoffset`. Never use locale formats like `'01/15/2024'`.
- **Avoid implicit conversions**: prefer matching data types in predicates and joins. Implicit conversions can affect estimates and index use; inspect the execution plan. When conversion is needed, cast the parameter or non-indexed expression when semantics permit.
- **Prohibit `SELECT *`**: always enumerate columns explicitly. `SELECT *` breaks consumers when schema changes, prevents covering index usage, and wastes network bandwidth.
- **Deterministic paging**: `TOP` and `OFFSET/FETCH` need an `ORDER BY` on a unique key set.
- **Avoid `NOLOCK`**: it returns dirty, missing, or duplicated rows. Use read committed snapshot or snapshot isolation instead.

## Indexing Guidelines

- **Covering indexes**: build key columns from equality, then range, then sort predicates; put remaining select-list columns in `INCLUDE`. Weigh the write and storage cost of every index.
- **Avoid functions on indexed columns in WHERE**: `WHERE YEAR(CreatedDate) = 2024` disables index seeks. Use range filters instead: `WHERE CreatedDate >= '20240101' AND CreatedDate < '20250101'`.
- **Watch for implicit conversions in JOINs**: mismatched join-key types can introduce conversions and impair index use. Keep types compatible and verify the execution plan.
- **Index foreign key columns**: SQL Server does not index foreign keys automatically; add an index on foreign key columns used in joins or cascading deletes.

## Dynamic SQL and Injection Prevention

- **Parameterize all dynamic SQL**: use `sp_executesql` with typed parameters, never string concatenation.
- **Sanitize object names with `QUOTENAME()`**: when dynamically referencing table or column names, wrap them in `QUOTENAME()` to prevent injection.
- **Never concatenate user input into SQL strings**: even internal tools must use parameterized queries.
- **Validate dynamic object names against `sys.objects`/`sys.columns`**: before using a dynamically provided name, verify it exists.

## Transaction and Error Handling

- **Procedure preamble**: start stored procedures with `SET NOCOUNT, XACT_ABORT ON;` before any `BEGIN TRAN`.
- **Use `BEGIN TRAN` / `COMMIT` / `ROLLBACK`** for multi-statement operations that must succeed or fail atomically.
- **Wrap transactions in `TRY...CATCH`**: in `CATCH`, run `IF XACT_STATE() <> 0 ROLLBACK;` and then `THROW;` (not `RAISERROR`) to re-raise the original error.
- **Keep transactions short**: long-held locks block other operations. Do not include user interaction or external calls inside transactions.

## Migration and Idempotency Constraints

- **All migration scripts must be idempotent**: running a script N times must produce the same result as running it once.
- **Use `CREATE OR ALTER`** for views, procedures, functions, and triggers, and `DROP ... IF EXISTS` for drops.
- **Check for column existence before `ALTER TABLE ADD`**: use `IF NOT EXISTS (SELECT 1 FROM sys.columns WHERE ...)`. Guard other object creation with `IF NOT EXISTS`.
- **Version migrations**: include a version number or timestamp comment at the top of each migration file.
- **Never modify a published migration**: if a deployed migration needs correction, create a new migration file. Modifying published migrations breaks environments that already applied the original.
- **Run against non-production first**: apply and verify migrations in a dev or test database before production.

### Renaming or Replacing a Column in Use

`sp_rename`, or a changed type, breaks every query that still expects the old column. When running code uses the column, spread the change over several releases:

1. **Add** the new column as nullable, or with a default.
2. **Write both** columns from every writer, including jobs and imports. Keep reading the old one.
3. **Backfill** existing rows in small batches, each in its own short transaction. Stay well below 5,000 rows per batch, because SQL Server may otherwise lock the whole table.
4. **Verify** that no row differs, treating NULLs as values, while both columns are still written.
5. **Switch reads** to the new column. Keep writing both until a rollback is no longer needed.
6. **Stop writing** the old column, then **drop** it in a later migration, after checking views, procedures, reports, and exports. The drop cannot be undone and needs explicit approval.

If nothing else uses the column, or downtime is agreed, one migration is enough.

## Query Performance

- **Avoid cursors**: set-based operations outperform row-by-row processing. Use window functions or `APPLY` instead.
- **Use `EXISTS` for existence checks and `IN` for value-membership checks**. Do not rewrite one form as the other solely for performance; inspect execution plans for costly queries.
- **Limit result sets**: use `TOP`, `OFFSET/FETCH`, or `WHERE` filters to avoid returning unnecessary rows.
- **Review execution plans**: for queries touching large tables, verify the plan uses seeks not scans.

## Security

- **Least privilege**: grant the minimum permissions needed; use read-only access for analysis. Prefer Microsoft Entra ID authentication over SQL logins for Azure SQL.
