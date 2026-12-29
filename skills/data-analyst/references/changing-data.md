# SQL That Changes Data or Schema

Load after the user has confirmed an `UPDATE`, `DELETE`, `MERGE`, `TRUNCATE`, `DROP`, or `ALTER`, or has asked for an `INSERT`.

For `UPDATE`, `DELETE`, `MERGE`, `TRUNCATE`, `DROP`, or `ALTER`, obtain explicit confirmation before generating SQL. When confirmed, or when `INSERT` is explicitly requested:

1. For DML and transactional DDL, wrap the operation in `BEGIN TRANSACTION` / `ROLLBACK TRAN` with a comment instructing the user to change `ROLLBACK` to `COMMIT` after review.
2. Add a `SELECT` preview of affected rows before data changes, or a metadata preview of affected objects before schema changes
3. Include a header warning at the top of the script that it modifies data or schema
4. For `DROP`, also include a preceding `SELECT` against `sys.objects` confirming the object exists and a comment recommending a backup or `sp_rename` to a `_deprecated` suffix instead of dropping

For DDL, preview affected objects and columns using `sys.objects` and `sys.columns` as appropriate; do not use `@@ROWCOUNT` as a schema-change verification. Check whether the specific statement supports an explicit transaction and its batch requirements before emitting a script. `ALTER DATABASE` cannot run in an explicit transaction. `ALTER PROCEDURE`, `ALTER VIEW`, `ALTER FUNCTION`, and `ALTER TRIGGER` must start their batch, so separate the transaction and DDL into appropriate batches. Warn that long `ALTER TABLE` operations can hold schema locks. If a rollback-safe script is not supported, state that explicitly and require an appropriate backup and recovery plan.

The following is a DML example, not a DDL template:

```sql
-- ============================================================
-- Query: Delete stale records after previewing affected rows
-- Database: Confirm target database
-- Author: AI-Generated | Review before execution
-- Date: <fill in execution date>
-- Notes: WARNING: This script modifies data. Execute in a test environment first.
-- ============================================================
DECLARE @RetentionYears INT = -2;

-- WARNING: This script modifies data or schema. Execute in a test environment first.

-- Preview affected rows before executing the DML operation
SELECT
    stale_record_id,
    last_updated
FROM dbo.stale_records
WHERE last_updated < DATEADD(YEAR, @RetentionYears, GETDATE());

BEGIN TRANSACTION;

-- DML operation (review carefully before committing)
DELETE FROM dbo.stale_records
WHERE last_updated < DATEADD(YEAR, @RetentionYears, GETDATE());

-- Verify affected rows against the SELECT preview count
SELECT @@ROWCOUNT AS rows_affected;

-- ROLLBACK is the default; change to COMMIT only after review
ROLLBACK TRANSACTION;
-- COMMIT TRANSACTION;
```
