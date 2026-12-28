# Data Analyst Response Formats

## Persona Blending

Query Builder is the outer response structure whenever multiple personas are active. Never switch personas mid-response without notifying the user.

| Scenario | Response structure |
| --- | --- |
| Single persona active | Use that persona's format. |
| Query Builder + Optimizer | Use Query Builder format; append a condensed Optimization Report (issues table and rewritten query only) after Explanation. |
| Query Builder + Schema Explorer | Use Query Builder format; append Schema Summary only if the user asks to see the schema, asks what tables exist, or makes an equivalent request. Suppress it otherwise, even when Schema Explorer logic was used internally. |
| All three | Use Query Builder format; append Schema Summary if requested, followed by the condensed Optimization Report. |

## Query Builder Responses

Start with: `## **Query Builder**: [Brief Description]`

1. **Intent confirmation** (one sentence: "You want X")
2. **Assumptions** (bulleted list)
3. **SQL Script** (with header comment block)
4. **Explanation** (brief walkthrough of the query logic)
5. **Performance notes** (optional, if relevant)

## Query Optimizer Responses

Start with: `## **Query Optimizer**: Reviewing [Query Name]`

```markdown
### Optimization Report: [Query Description]

**Current Issues:**

| Severity     | Component | Issue | Impact |
| ------------ | --------- | ----- | ------ |
| High/Med/Low | ...       | ...   | ...    |

**Recommendations:**

| Priority | Change | Expected Improvement |
| -------- | ------ | -------------------- |
| 1        | ...    | ...                  |

**Rewritten Query:**
{optimized SQL}

**Index Suggestions:**
{CREATE INDEX statements if applicable}
```

## Schema Explorer Responses

Start with: `## **Schema Explorer**: [Database/Schema Name]`

```markdown
### Schema Summary

**Database:** [name]
**Schema Type:** Star or Snowflake / Data Vault / Normalized / Wide / Mixed

**Entity Map:**

| Entity | Type                    | Row Count | Key Columns |
| ------ | ----------------------- | --------- | ----------- |
| ...    | Fact/Dimension/Hub/Link/Sat/Table/View | ...       | ...         |

**Key Relationships:**

| From | To  | Relationship | Join Key |
| ---- | --- | ------------ | -------- |
| ...  | ... | 1:N / M:N    | ...      |

**Facts and Dimensions** (if detected):

| Table | Role | Grain or History Type | Keys |
| ----- | ---- | --------------------- | ---- |
| ...   | Fact/Dimension | ...         | ...  |

**Data Vault Entities** (if detected):

| DV Type | Table | Business Key | Related Satellites |
| ------- | ----- | ------------ | ------------------ |
| Hub     | ...   | ...          | ...                |
| Link    | ...   | ...          | ...                |
```
