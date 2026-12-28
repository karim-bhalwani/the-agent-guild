# Data Vault 2.0 Reference

> Deep-dive reference. Loaded on demand for Data Vault schema design and loading patterns.
> Choose the model first: see "Choosing a Warehouse Model" in the skill.

Examples use Delta types. On SQL Server, use `BINARY(32)` for hashes, `DATETIME2(7)` for dates (its
`TIMESTAMP` type is a row version, not a date), and `NVARCHAR` for text.

## Core tables

| Table | Holds | Loading |
| --- | --- | --- |
| Hub | One row per business key | Insert new keys only |
| Link | One row per relationship between hubs | Insert new combinations only |
| Satellite | Descriptive attributes and their history, on one hub or link | Insert when attributes change |
| Effectivity satellite | When a link's relationship was valid | Insert when it starts or ends |

Create one hub per business concept, and split satellites by source and by how often the attributes
change.

```sql
CREATE TABLE hub_customer (
    customer_hk    BINARY     NOT NULL,
    customer_id    STRING     NOT NULL,
    load_date      TIMESTAMP  NOT NULL,
    record_source  STRING     NOT NULL
);

CREATE TABLE link_customer_order (
    customer_order_hk  BINARY     NOT NULL,
    customer_hk        BINARY     NOT NULL,
    order_hk           BINARY     NOT NULL,
    load_date          TIMESTAMP  NOT NULL,
    record_source      STRING     NOT NULL
);

CREATE TABLE sat_customer_details (
    customer_hk     BINARY     NOT NULL,
    load_date       TIMESTAMP  NOT NULL,
    applied_date    TIMESTAMP,
    hash_diff       BINARY     NOT NULL,
    first_name      STRING,
    last_name       STRING,
    record_source   STRING     NOT NULL
);
```

Keys: `customer_hk` for the hub, `customer_order_hk` for the link, and `customer_hk` with
`load_date` for the satellite. Test their uniqueness, because Delta does not enforce primary keys.

## Key rules

- **Load date**: when the batch arrived in the warehouse. Use one value for the whole batch. It is not
  the source system's timestamp.
- **Source or business time**: keep it in its own column, such as `applied_date`. Mixing it into the
  load date breaks version order when data arrives late.
- **Hash keys**: SHA-256 of the business key after trimming and applying one agreed letter case, as
  UTF-8. Do not change case if the source treats `ab1` and `AB1` as different keys.
- **Several parts in one hash**: join them with a delimiter and replace `NULL` with a fixed marker.
  `concat_ws` skips `NULL`, so without the marker different rows can get the same hash.
- **Record source**: a stable name for the source system and table.
- Document these choices as warehouse conventions so analysts know which date to use.

## Loading patterns

`batch_load_date` is set once per batch by the orchestrator and reused on retries.

### Hub

```python
from pyspark.sql import functions as F


def hash_of(*columns: str):
    parts = [F.coalesce(F.trim(F.col(name).cast("string")), F.lit("^^")) for name in columns]
    return F.unhex(F.sha2(F.concat_ws("||", *parts), 256))


keyed = source_df.withColumn("customer_id", F.upper(F.trim("customer_id"))).withColumn(
    "customer_hk", hash_of("customer_id")
)

new_hubs = (
    keyed.select("customer_hk", "customer_id")
    .dropDuplicates(["customer_hk"])
    .join(spark.read.table("hub_customer").select("customer_hk"), "customer_hk", "left_anti")
    .withColumn("load_date", F.lit(batch_load_date))
    .withColumn("record_source", F.lit("crm.customers"))
)
new_hubs.write.mode("append").saveAsTable("hub_customer")
```

### Satellite

Compare each incoming row with the latest stored version, so a value that changes back is still
recorded. The batch must hold one row per customer; apply several changes in order, one batch each.

```python
from pyspark.sql import Window

attributes = ["first_name", "last_name"]
latest = Window.partitionBy("customer_hk").orderBy(F.col("load_date").desc())

current = (
    spark.read.table("sat_customer_details")
    .withColumn("rn", F.row_number().over(latest))
    .where("rn = 1")
    .select("customer_hk", "hash_diff")
)

changed = (
    keyed.withColumn("hash_diff", hash_of(*attributes))
    .join(current, ["customer_hk", "hash_diff"], "left_anti")
    .select(
        "customer_hk",
        F.lit(batch_load_date).alias("load_date"),
        F.col("source_updated_at").alias("applied_date"),
        "hash_diff",
        *attributes,
        F.lit("crm.customers").alias("record_source"),
    )
)
changed.write.mode("append").saveAsTable("sat_customer_details")
```

## Query helpers

- **PIT table**: per entity and snapshot date, the satellite versions that applied. Build it when
  queries join several satellites.
- **Bridge table**: pre-joined paths across several links.
- **Reporting mart**: publish star schemas on top, so most analysts never query the raw vault. See
  [dimensional-modeling.md](./dimensional-modeling.md).
