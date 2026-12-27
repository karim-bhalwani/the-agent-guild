# Domain-Specific Debug Checklists

Load this reference when investigating Spark/PySpark, LLM/RAG, or pipeline orchestration failures.

## Spark / PySpark

- Check `spark.sql.shuffle.partitions`; the default 200 can be inappropriate.
- Check null join keys for silent data loss.
- Check data skew through task durations and the Spark UI.
- Compare schema inference with an explicit schema.
- Check `.mode("overwrite")` without `replaceWhere` for unintended table replacement.
- Check broadcast join thresholds for small tables.
- Use `.count()` only as an action you explicitly account for in the reproduction and cleanup path.

## LLM / RAG

- Check prompt templates for injection or formatting errors.
- Check whether retrieval returns relevant chunks.
- Check token limits for context truncation.
- Check embedding model version mismatch between the index and query.
- Check API rate limits and retry logic.
- Check for PII leakage in context windows.

## Pipeline Orchestration

- Check DAG dependency ordering.
- Check sensor timeout and poke intervals.
- Check retry configuration and backoff strategy.
- Check connection or credential expiry.
- Check for race conditions in parallel tasks.
