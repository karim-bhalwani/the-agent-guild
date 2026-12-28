---
name: data-engineering
description: "Design, build, and load data warehouses and pipelines: dimensional (star schema), Data Vault, and lakehouse models, PySpark, dbt, and data quality. USE FOR: choosing and building a warehouse model, building or tuning ETL/ELT pipelines, and Spark/dbt performance. DO NOT USE FOR: ad-hoc SQL or querying an existing warehouse (use data-analyst), deprecation audits (use data-deprecation-analysis), RAG pipelines (use llm-app-patterns), or CI/CD (use ops)."
argument-hint: "[pipeline or data task]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.2"
  updated: "28-December-2026"
  dependencies: []
---

# Data Engineering Skill

> Version: 2.0.2 | Updated: 28-December-2026 | Architect: Karim Bhalwani |

Designs, builds, and loads the warehouse: physical models, pipelines, Spark tuning, dbt, and data quality.

**Role split**: this skill produces trusted tables. `data-analyst` answers questions from them. The architect approves the overall design; record the approved model in the spec before building it.

## Behavioral Directives

- **One clear approach**: recommend a single implementation path. Present alternatives only when you can cite a concrete, measurable tradeoff (e.g., 2x higher latency but 50% lower cost) supported by the user's stated requirements. Do not present alternatives based on general performance assumptions. Do NOT list anti-patterns as options.
- **Discovery before implementation**: before writing pipeline code, verify: source schema shape, target write mode, partition strategy, and idempotency guarantees.
- **Fail fast, explain clearly**: error messages from validators and quality checks must double as remediation instructions for the next agent or human.

## Pipeline Routing Guide

Answer these four questions in order to determine the correct pattern. If the pipeline spans multiple transformation scopes (e.g., both Silver and Gold), address each layer separately in order. If the request is ambiguous about scope, ask one clarifying question before proceeding.

### 1. What is your data source type?

- **Batch** (historical snapshots, full scans, scheduled loads) → Go to **Step 2**
- **Streaming** (real-time events, CDC, append-only feeds) → Go to **Streaming Patterns** below

### 2. For batch pipelines: What transformation scope?

- **No transformation** (raw ingestion) → Use **Bronze Layer** (append-only, schema-on-read)
- **Deduplication, conformance, SCD** → Use **Silver Layer** (MERGE with schema enforcement)
  - Type 1 SCD (overwrite current) → Use `whenMatchedUpdateAll` in MERGE
  - Type 2 SCD (preserve history) → Use `valid_from` / `valid_to` columns, or satellites when the warehouse is a Data Vault
- **Reporting model** → Use **Gold Layer** (star schema by default; see [Choosing a Warehouse Model](#choosing-a-warehouse-model))

### 3. What transformation framework?

- **SQL-dominant, multiple models, clear lineage** → Use **dbt** (staging → intermediate → marts)
- **Complex logic, UDFs, feature engineering** → Use **PySpark DataFrame API**
- **Both SQL and complex logic** → Use **dbt for SQL models + PySpark for heavy transforms**

### 4. Data quality requirements?

- **Schema validation at entry** → Validate against the expected schema at the Bronze/Staging boundary; preserve raw Bronze records and route failures to quarantine without mutating or dropping the landed payload
- **Business rule checks** → Implement Great Expectations suite or dbt custom generic tests in Silver/Intermediate
- **Monitoring & alerting** → Add row count / null rate / freshness checks on Gold layer

### Streaming Patterns

> **Architecture approval required**: these patterns are reference material only. Do NOT implement real-time streaming without explicit architecture approval. If the user requests streaming help, ask: "Has architecture approval been granted for this streaming pipeline? If so, reference the approval." If the user confirms, proceed. If not, provide only the conceptual pattern names from this section, no code, and suggest an equivalent batch/micro-batch design.

- **File ingestion** (cloud storage) → Use Auto Loader or Spark Structured Streaming
- **CDC or change feed** → Use MERGE with sequence column for deterministic ordering
- **Append-only events** → Use Streaming write with checkpointing
- **Windowed aggregation** → Use stateful streaming with watermark

## Choosing a Warehouse Model

Follow the model the project already uses. For a new warehouse, start from the need, and treat a Data Vault as an option rather than the default.

| Model | Choose it when | Cost |
| --- | --- | --- |
| **Star schema** (default for reporting) | People and BI tools query it directly | History rules must be decided per attribute |
| **Data Vault** | Many changing sources, strict audit needs, and a team that can automate loading | Many tables and joins; still needs reporting marts on top |
| **Normalized core** (Inmon-style) | One agreed enterprise model is needed before the marts | Slow to agree on; also needs marts |
| **Wide table** | One well-defined use, such as a dashboard or a feature set | Repeated values, and rebuilds when attributes change |

These combine: a Data Vault or normalized core can feed star schemas. Medallion describes layers, not a model, so choose a model for silver and for gold.

Whatever you choose, document the grain, version column, current-row rule, and placeholder rows as [warehouse conventions](../data-analyst/references/warehouse-conventions.md), so analysts do not have to guess.

## Dimensional Modeling

Declare the grain first, then the dimensions, then the facts. Use surrogate keys, an unknown member, and conformed dimensions. Keep history (Type 2) only for attributes whose past value matters, and look up the version that was valid when the event happened.

> Fact types, history types, and loading code: [references/dimensional-modeling.md](./references/dimensional-modeling.md)

## Medallion Architecture

### Bronze (Raw Ingestion)

- Append-only raw payload, schema-on-read; validation must not rewrite or drop landed records
- Preserve source metadata: `_source_file`, `_ingested_at`, `_batch_id`
- Partition by ingestion date: `_ingested_date`
- No transformations, no deduplication

### Silver (Conformed)

- Schema enforcement with `MERGE` (Type 1 or Type 2 SCD)
- Deduplication, null handling, type casting
- Business keys as primary identifiers
- Partition by business date or entity key prefix

### Bronze-to-Silver Pattern (PySpark)

```python
from delta.tables import DeltaTable

target = DeltaTable.forPath(spark, silver_path)
target.alias("t").merge(
    bronze_df.alias("s"),
    "t.business_key = s.business_key"
).whenMatchedUpdateAll(
    condition="s._ingested_at > t._ingested_at"
).whenNotMatchedInsertAll().execute()
```

### Delta Write Patterns

Use `MERGE` for CDC and upserts; use `replaceWhere` for deterministic partition refresh. Never use a bare `.mode("overwrite")` on a full table.

```python
# MERGE for CDC / upsert
(
    delta_table.alias("target")
    .merge(source_df.alias("source"), "target.id = source.id")
    .whenMatchedUpdateAll()
    .whenNotMatchedInsertAll()
    .execute()
)

# replaceWhere for idempotent partition refresh
(
    df.write.format("delta")
    .mode("overwrite")
    .option("replaceWhere", "event_date = '2026-02-20'")
    .save(target_path)
)
```

### Schema Validation at the Ingest Boundary

Validate the DataFrame against an explicit contract before any transformation runs, so drift fails the run instead of propagating downstream.

```python
def validate_schema(df: DataFrame, expected: T.StructType) -> None:
    """Fail fast if schema does not match."""
    if df.schema != expected:
        raise ValueError(f"Schema mismatch. Expected: {expected}. Got: {df.schema}")
```

> For the richer validator with agent-legible remediation output, use [scripts/validate_schema.py](./scripts/validate_schema.py).

### Gold (Business)

- Pre-aggregated, query-optimized views
- Star schema by default; a wide table for a single, well-defined use
- Partition by common query dimensions (date, region)
- Z-ORDER on high-cardinality filter columns

## Data Vault 2.0

Applies only when the project uses or has approved a Data Vault. Three core table types: **Hubs** (business keys, append-only), **Links** (relationships between hubs), **Satellites** (descriptive attributes, Type 2 history). Hash keys use SHA-256 of normalized business keys. Load date = when the batch reached the warehouse; keep the source's own timestamp in a separate column.

> Full DDL patterns, loading code, and PIT/Bridge tables: [references/data-vault.md](./references/data-vault.md)

## PySpark Optimization

Key rules: target 128-256MB per partition, broadcast tables < 100MB, filter before joins, prefer explicit `StructType` over `inferSchema`, enable AQE (`spark.sql.adaptive.enabled = true`).

- Use `coalesce()` to reduce partition count (no shuffle); use `repartition()` only when changing the hash partitioning of the output.
- Set `spark.sql.shuffle.partitions` explicitly rather than relying on the default.
- Apply partition pruning: every filter on a partition key must reference the bare column so the predicate pushes down.
- Check broadcast join keys for nulls before joining; null keys cause silent data loss.

> Full tuning guide with code examples, skew handling, and config reference: [references/pyspark-optimization.md](./references/pyspark-optimization.md)

## PySpark Coding Standards

- **DataFrame API over RDD.** Always `import pyspark.sql.functions as F` and use `F.col()` notation.
- Chain transformations logically; break long chains with `\` or parentheses for readability.
- Prefer built-in Spark functions over Python UDFs; UDFs bypass Catalyst optimizer and hurt performance.
- Validate DataFrames at pipeline or stage boundaries before downstream transformations or writes ("fail fast"); validate transformed outputs against their next-stage contract.
- **Never `.collect()` large DataFrames**: `.collect()` pulls all data to the driver, causing OOM. Use `.limit(n).collect()` for sampling, or write to storage.
- **Cache strategically**: `.cache()` or `.persist(StorageLevel.MEMORY_AND_DISK)` for DataFrames reused 3+ times. Always `.unpersist()` when done to free memory.
- **Broadcast small tables in joins**: wrap with `F.broadcast(small_df)` for any join side < ~100 MB to avoid full shuffle.
- Default write format is `delta`. Use `mergeSchema=True` for additive schema evolution; `overwriteSchema=True` only when intentionally replacing the schema.
- Prefer `MERGE INTO` (upsert) over full overwrites for incremental loads.

## dbt Transformation Patterns

Three-layer model organization: `staging/` (1:1 source mirrors), `intermediate/` (business logic), `marts/` (final entities). Naming: `stg_<source>__<entity>`, `int_<entity>__<verb>`, `fct_<entity>` / `dim_<entity>`. Test every primary key with `unique` + `not_null`.

> Full patterns with incremental strategies, YAML examples, and project scaffolding: [references/dbt-patterns.md](./references/dbt-patterns.md)

## Data Quality Frameworks

Gate pattern: `Source -> Schema Validation -> Null/Range Checks -> Uniqueness -> Business Rules -> Write`. Fail fast at entry point, quarantine rejected records (never silently drop), alert on threshold breaches.

> Full guide with Great Expectations, dbt tests, quarantine code, and alert thresholds: [references/data-quality.md](./references/data-quality.md)

## SQL Optimization

Key rules: CTEs over subqueries, EXISTS over IN, window functions over self-joins, composite indexes with most selective column first. Always run `EXPLAIN ANALYZE` on slow queries and `ANALYZE` tables after bulk loads.

> Full reference with index design, query patterns, EXPLAIN reading guide, and anti-patterns: [references/sql-optimization.md](./references/sql-optimization.md)

## Pipeline Orchestration Patterns

Core rules: idempotent tasks (re-runnable without side effects), `execution_date` for time partitioning, sensor timeouts always set, retry with exponential backoff, alert on task failure (not just DAG failure).

> Full patterns with code examples, circuit breakers, and DAG design: [references/pipeline-orchestration.md](./references/pipeline-orchestration.md)

## Definition of Done

- [ ] Pipeline is idempotent (re-runnable without side effects)
- [ ] Grain stated and tested for uniqueness; warehouse conventions documented for analysts
- [ ] Data quality checks pass (schema validation, null/range checks, uniqueness)
- [ ] dbt tests pass (`unique`, `not_null`, `relationships` on all keys)
- [ ] Spark jobs have no shuffle spills and partitions are within 128-256MB target
- [ ] Quarantine table exists for rejected records (no silent data drops)

## When to Load This Skill

- Building or reviewing any data pipeline (ETL/ELT)
- Optimizing Spark jobs or SQL queries
- Choosing, designing, or changing a warehouse model
- Implementing data quality checks
- Working with dbt models or Airflow DAGs
- Reviewing pipeline architecture

## Constraints

- Does NOT answer ad-hoc business questions or write one-off report queries (use `data-analyst`)
- Does NOT manage cloud infrastructure (use ops skill for IaC)
- Does NOT build ML model training pipelines (use ai-engineer agent)
- Does NOT implement real-time streaming without explicit architecture approval (see Streaming Patterns section for reference patterns that require this approval)
- Does NOT skip schema validation even for exploratory pipelines

## Common Traps

| Trap                                         | Why It Fails                                                       | Correct Approach                                                                                     |
| -------------------------------------------- | ------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------- |
| Using `inferSchema` in production            | Non-deterministic across files, slow on large datasets             | Define explicit `StructType` schema. Store as JSON or Python constant                                |
| `repartition()` before `coalesce()`          | Triggers a full shuffle only to reduce partitions                  | Use `coalesce(n)` to reduce without shuffle. Only `repartition(n, col)` when changing partition keys |
| Running `OPTIMIZE` + `ZORDER` on every write | Compaction overhead exceeds benefit for small/frequent writes      | Schedule `OPTIMIZE` as a separate maintenance job (daily or after N writes)                          |
| Aggregation in a streaming table             | Streaming tables are append-only; aggregates require recomputation | Use a Materialized View with batch read for Gold-layer aggregations                                  |
| `UNION` of streaming sources                 | Non-deterministic ordering, potential data loss on failure         | Use multiple append flows (fan-in), one per source                                                   |
| `SELECT *` in production queries             | Reads unnecessary columns, breaks on schema changes                | Explicitly name required columns                                                                     |
| Functions on indexed columns in `WHERE`      | Breaks predicate pushdown (e.g., `WHERE UPPER(name) = 'X'`)        | Use computed/generated columns or functional indexes                                                 |
| `cache()` without `unpersist()`              | Memory leak across long-running jobs                               | Cache only when reused 3+ times; always `unpersist()` after last use                                 |
| Implicit type conversions in joins           | Silent mismatches cause wrong results or slow hash joins           | Cast join keys to identical types explicitly before the join                                         |
| Skipping schema validation in Bronze         | Corrupt upstream data propagates silently to Silver/Gold           | Validate after raw landing; quarantine failures without dropping or mutating Bronze records          |
| Hardcoded file paths or connection strings   | Breaks across environments (dev/staging/prod)                      | Use parameterized paths and environment-based configs (env vars, Airflow Variables)                  |
| Non-idempotent pipeline tasks                | Re-runs create duplicates or partial writes                        | Use MERGE or `replaceWhere` overwrite semantics; design for safe re-execution                        |

## Integration Points

- **architect**: Provides data model specs and pipeline architecture decisions
- **guardian**: Reviews pipeline code for quality, security (secret handling), and performance
- **ops**: Handles CI/CD pipeline deployment and Airflow DAG scheduling
- **context-engineer**: Documents data lineage and pipeline decisions in the Construct
- **data-analyst**: Answers questions from the finished tables. Give it the grain and warehouse conventions; it reports missing tables or slow models back

## References

Load these on demand for deep-dive guidance. Read the relevant reference before writing code for that domain. If a reference file cannot be loaded, state which file is missing and provide guidance based only on the patterns documented in this skill file. Do not fabricate content from unavailable references.

### Reference Guides

- [PySpark Optimization](./references/pyspark-optimization.md) - partitioning, joins, broadcast, skew handling, shuffle reduction, memory tuning
- [dbt Patterns](./references/dbt-patterns.md) - model organization, naming, incremental strategy, testing, documentation
- [Dimensional Modeling](./references/dimensional-modeling.md) - grain, fact and dimension types, history, Type 2 and fact loading
- [Data Vault 2.0](./references/data-vault.md) - hubs, links, satellites, hash key rules, load date conventions. **Load only for a Data Vault.**
- [SQL Optimization](./references/sql-optimization.md) - index strategy, query patterns, EXPLAIN analysis, anti-patterns
- [Data Quality](./references/data-quality.md) - Great Expectations, quality gate pattern, dbt tests, monitoring
- [Pipeline Orchestration](./references/pipeline-orchestration.md) - Airflow best practices, error handling, retry patterns
- [Response Formats](./references/response-formats.md) - Optimization Report template. **Load when delivering an optimization review.**

### Scripts

- [validate_schema.py](./scripts/validate_schema.py) - DataFrame schema contract validator. Run at pipeline or stage boundaries before downstream transformations or writes, and validate transformed outputs when they cross a stage contract. Catches missing columns, type mismatches, and nullable violations, and produces agent-legible remediation instructions on failure.

<!-- deterministic-operation: scripts/validate_schema.py -->
