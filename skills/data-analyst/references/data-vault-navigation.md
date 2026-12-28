# Data Vault 2.0 - Navigation Protocol

> Deep-dive reference. Loaded on demand when queries target a Data Vault warehouse.

## Step 0: Discover the DV Layout

DV warehouses vary in schema organization. Run schema discovery first - never assume a layout.

| Common Schema Names       | Layer               | Contents                                                      |
| ------------------------- | ------------------- | ------------------------------------------------------------- |
| `raw`, `rdv`, `DV`, `dbo` | Raw Data Vault      | Hubs, Links, Satellites, Effectivity Satellites               |
| `biz`, `bdv`, `bv`        | Business Data Vault | PIT tables, Bridge tables, Computed Satellites, Same-As Links |
| `mart`, `im`, `br`, `rpt` | Information Mart    | Dimensions (SCD1/SCD2), Fact tables, Star Schema views        |
| `staging`, `stg`, `psa`   | Staging / PSA       | Landing tables with pre-computed hash keys                    |
| `Admin`, `meta`, `ctrl`   | Metadata            | ETL metadata, batch control, DV metadata catalogs             |

**Action**: Run the DV detection query from [schema-exploration-reference.md](./schema-exploration-reference.md) to map the actual layout.

## Step 1: Identify DV Entity Types

Detect both naming conventions (case-insensitive matching):

| Entity           | Prefix Variants                                        | Example Names                                           |
| ---------------- | ------------------------------------------------------ | ------------------------------------------------------- |
| Hub              | `Hub_`, `HUB_`, `hub_`, `h_`                           | `Hub_Customer`, `HUB_CUSTOMER`, `hub_customer`          |
| Link             | `Link_`, `LNK_`, `lnk_`, `link_`, `l_`                 | `Link_Customer_Order`, `LNK_ORDER_PRODUCT`               |
| Satellite (Hub)  | `Sat_`, `SAT_`, `sat_`, `s_`                           | `Sat_Customer_Details`, `SAT_CUSTOMER_DETAILS`          |
| Satellite (Link) | `Sat_`, `SAT_`, `LSAT_`, `lsat_`                       | `Sat_Order_Product_Status`                              |
| Effectivity Sat  | `Eff_Sat_`, `EFF_SAT_`, `ESAT_`, `eff_sat_`, `EffSat_` | `Eff_Sat_Customer_Plan`, `EffSat_Customer_Plan` |
| PIT              | `PIT_`, `pit_`                                         | `PIT_Customer`, `pit_customer`                          |
| Bridge           | `Bridge_`, `BRG_`, `brg_`, `br_`                       | `Bridge_Order`, `BRG_ORDER`                             |
| Reference        | `Ref_`, `REF_`, `ref_`                                 | `Ref_Country`, `REF_COUNTRY`                            |
| Dimension        | `Dim_`, `DIM_`, `dim_`                                 | `Dim_Customer`, `DIM_CUSTOMER`                          |
| Fact             | `Fact_`, `FCT_`, `fct_`, `fact_`                       | `Fact_Sales`, `FCT_SALES`                               |

## Step 2: Check for Metadata Catalogs

Some DV warehouses maintain metadata tables that describe the model. Check for these:

```sql
-- Check for DV metadata catalog tables
SELECT s.name AS schema_name, t.name AS table_name
FROM sys.tables AS t
INNER JOIN sys.schemas AS s ON t.schema_id = s.schema_id
WHERE t.name LIKE '%Meta_Data%'
   OR t.name LIKE '%metadata%'
   OR t.name LIKE '%meta_config%'
   OR t.name LIKE '%batch_control%'
ORDER BY s.name, t.name;
```

If found, query them to understand source-to-target mappings before writing joins.

## Step 3: Choose the Right Query Layer

**Decision order** (prefer the highest available layer):

1. **Information Mart views/tables** (`Dim_*`, `Fact_*`, `FCT_*`) - if they exist and answer the question, use them with [dimensional-querying-patterns.md](./dimensional-querying-patterns.md).
2. **PIT / Bridge tables** - if the question requires multi-satellite joins on a single Hub, check for a PIT table first. If the question traverses multiple Links, check for a Bridge.
3. **Business Vault computed satellites** - pre-calculated business rules, aggregations.
4. **Raw Data Vault** (Hub + Link + Satellite joins) - the universal fallback. Always works, but requires temporal filtering.

## Step 4: Understand DV Column Anatomy

Column names vary between warehouses. Map what you find to these roles, then settle the version
column and current-row rule with [warehouse-conventions.md](./warehouse-conventions.md).

| Role | Common names | Found in | Purpose |
| --- | --- | --- | --- |
| Hash key | `HK_*`, `*_hk`, `*_hash_key` | All DV entities | Primary or foreign key, `BINARY(32)` or `CHAR(64)` for SHA-256 |
| Business key | `*_bk`, `*_id` | Hubs | Key the business uses |
| Load date | `load_date`, `load_dts`, `LDTS` | All DV entities | When the warehouse received the row |
| Business or reporting date | `applied_date`, `effective_from`, `reporting_date` | Some satellites | When the row applies in the business |
| Load end date | `load_end_date`, `LEDTS` | Some satellites | When a newer version replaced the row; often absent |
| Hash difference | `hash_diff`, `HASHDIFF`, `HD_*` | Satellites | Detects changed attributes |
| Record source | `record_source`, `rec_src`, `RSRC` | All DV entities | Where the row came from |
| Relationship dates | `effective_from`, `effective_to` | Effectivity satellites | When the relationship was valid |
| Snapshot date | `snapshot_date`, `pit_date` | PIT tables | Date the snapshot describes |
| Satellite pointers | `*_load_date`, `LDTS_*` | PIT tables | Version of each satellite to join |

If a table has both a load date and a business date, they answer different questions. Do not
choose one silently.

## Ghost Records

Some vaults insert placeholder rows so PIT tables can use plain inner joins. Check whether this one
does; common markers are:

- An all-zero hash key
- A very early date, such as `1900-01-01`
- A record source such as `GHOST` or `SYSTEM`

Exclude them from counts and lists. Filter inside the satellite CTE or the join condition, not in the
final `WHERE` clause after a `LEFT JOIN`.
