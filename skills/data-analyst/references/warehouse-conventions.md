# Warehouse Conventions

> Loaded on demand before writing history, current-state, or as-of-date queries.

Warehouses that use the same model still differ in column names, in how they mark the
current row, and in which date can be trusted. A wrong choice returns plausible but wrong
numbers, so never guess it.

## Where to find the conventions

Work through these in order and stop at the first that answers the question:

1. **Project documentation**: a "Warehouse conventions" section in
   `.copilot/context/PROJECT_CONTEXT.md`, or modeling standards the user supplies.
2. **The schema**: column names and types, keys, view definitions, and loading code. Use
   [schema-exploration-reference.md](./schema-exploration-reference.md).
3. **The user**: ask one specific question that names the candidates, for example "This table
   has both `load_date` and `reporting_date`. Which one decides the current row?"

State the convention you used, and where it came from, in the query's `Notes` line. If it is
still unconfirmed, mark it as an assumption.

## What to establish

| Convention | Why it matters | Common variants |
| --- | --- | --- |
| Model type | Decides which query patterns apply | Star or snowflake, Data Vault, normalized, wide table |
| Version column | Orders the versions of a row | `load_date`, `valid_from`, a reporting or business date |
| Current-row rule | Picks one row per entity | `is_current = 1`, open end date, latest version |
| Open end date | Marks a row that is still valid | `NULL`, `9999-12-31` |
| End date included? | Avoids gaps and double matches | Excluded: next row starts at the same instant. Included: next row starts one unit later |
| Placeholder rows | Would distort counts | Key `-1` or `0`, all-zero hash key, date `1900-01-01`, source `GHOST` |
| Deleted rows | Decides whether they count | `is_deleted`, status column, row removed |
| Time zone | Moves records between days | UTC, local time |
| Naming | Maps names to table roles | `dim_`/`fct_`, `hub_`/`link_`/`sat_`, no prefixes |

## Two kinds of date

- **When the warehouse received it**: `load_date`, `load_dts`, `inserted_at`. Answers "what did
  our reports say on that day?"
- **When it was true in the business**: `effective_from`, `order_date`, a reporting date. Answers
  "what was true on that day?"

They differ whenever data arrives late or is corrected. If a table has both and the question
does not settle which is meant, ask.

## Template for your project

Copy this section into your project's `PROJECT_CONTEXT.md` and fill it in. Keep your own table
and column names there, in your private project, and not in this shared skill.

```markdown
## Warehouse conventions

- Model type:
- Schemas and layers:
- Version column:
- Current-row rule:
- Open end date value, and whether end dates are included:
- Placeholder rows to exclude:
- Deleted rows:
- Time zone:
- Naming patterns:
- Preferred tables or views for reporting:
```
