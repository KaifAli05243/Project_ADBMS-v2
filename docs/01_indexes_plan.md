# First Indexing Plan (Task 2)  — to be MEASURED in Task 5

**Principle (Storage vs Performance):** no index is added because it "sounds useful". Each candidate below states the query it serves, a *hypothesis*, its cost, and how it will be judged. Indexes that fail the test stay in the report as negative evidence.

## 1. Baseline = what `01_ddl.sql` already creates (the "BEFORE" state)
InnoDB automatically indexes: every **PRIMARY KEY**, every **UNIQUE**, and every **FOREIGN KEY column** (if no usable index exists). So `aid_transaction` already has single-column indexes on `activity_id`, `tx_type_code`, `currency_code`, `provider_org_id`, `receiver_org_id`, `aid_type_code`, `finance_type_code`, `flow_type_code`, `recipient_country_code`.
Capture this list with `V7` in `sql/01_ddl_verify.sql` and the size with:

```sql
SELECT TABLE_NAME, ROUND(DATA_LENGTH/1048576,1) AS data_mb, ROUND(INDEX_LENGTH/1048576,1) AS index_mb
FROM information_schema.TABLES WHERE TABLE_SCHEMA='iati_pk' AND TABLE_NAME NOT LIKE 'stg\_%' ORDER BY DATA_LENGTH DESC;
```

## 2. Candidate indexes (created later in `06_indexes.sql`, after the bulk load)
| ID | Index | Table | Serves | Hypothesis | Cost / risk | Verdict criterion |
|---|---|---|---|---|---|---|
| IX1 | `(activity_id, tx_type_code, tx_date)` | aid_transaction | BQ3 commitments vs disbursements per activity; window queries per activity | **Helps**: one index serves join + type filter + date order; may *replace* the single `activity_id` FK index | ~ 8–10 MB; slower bulk insert | rows read and time drop ≥ 30 % on Q3/Q-window |
| IX2 | `(tx_year, tx_type_code, currency_code)` | aid_transaction | BQ1 yearly totals by type, USD only | **Helps** (covering for GROUP BY year, type) | ~ 6 MB | `EXPLAIN ANALYZE` shows index-only scan, no temp table |
| IX3 | `(currency_code, tx_type_code)` | aid_transaction | "USD disbursements" | **Expected NOT to help**: USD ≈ half the table → optimizer may ignore it (low selectivity). Kept to document a *negative result*. | wasted space | optimizer chooses full scan |
| IX4 | `(reporting_org_id, status_code)` | activity | BQ1/BQ3 per donor and status | Helps a little (11 k rows only) — likely **marginal** | small | difference < 10 % ⇒ drop |
| IX5 | `(scope_basis)` / `(is_pakistan_scope)` | activity | filter in nearly every query | **Expected NOT to help**: ≈ 83 % of rows are in scope; also no usable index on generated flag with such skew | small | optimizer ignores |
| IX6 | `(in_pk_bbox, latitude, longitude)` | activity_location | BQ4 geographic filter | Helps for the bounding-box query | ~ 2 MB | range scan instead of full scan |
| IX7 | `(activity_id, date_type_code, date_value)` | activity_date | lifecycle queries (start→end duration) | Helps join + type filter | small | |
| IX8 | `(activity_id, period_start)` | activity_budget | budget-vs-actual over time | Helps temporal join | small | |
| IX9 | `FULLTEXT (title, description)` | activity | keyword search ("flood", "polio") | Replaces `LIKE '%…%'` full scans | large (description up to 26 k chars) | compare to `LIKE` on 11 k rows — may be unnecessary at this size |
| IX10 | **Functional** `((CAST(last_updated_at AS DATE)))` | activity | timeliness by update date (BQ5) | MySQL replacement for a "partial/expression index" | small | |

> MySQL has no *partial* index (`CREATE INDEX … WHERE`). The substitutes are (a) a generated column + index, (b) a functional index (8.0.13+), (c) a small summary table. Task 5 states which was used and why.

## 3. Partitioning candidate (Task 5 decision, documented here as a known conflict)
`aid_transaction PARTITION BY RANGE (tx_year)` would let year-restricted queries read only some partitions (**partition pruning**). In MySQL, however:
1. **foreign keys are not supported on partitioned InnoDB tables**, and
2. the **partition column must be part of every PRIMARY/UNIQUE key** (we would need `PRIMARY KEY (tx_id, tx_year)`).

That means partitioning trades away **9 foreign keys on the fact table** for speed — a direct *Integrity vs Speed* trade-off. Plan: test on a copy `aid_transaction_part` (no FKs) and measure; the production table keeps its FKs unless the gain is large. Either result goes in the report.

## 4. Other techniques to compare against indexes (need ≥ 2 techniques per heavy query)
- **Query rewrite** (e.g. correlated subquery → join + window function; `NOT IN` → `NOT EXISTS`).
- **Summary table** `activity_financial_summary` (DN1) versus on-the-fly aggregation.
- **Covering index** so the query never touches the table rows.

## 5. Rules for the experiment (so results are comparable)
1. Create indexes **after** the bulk load (faster load; document load time with and without).
2. Warm the cache: run each query once, then record the **median of 3 runs** (`SET profiling` is deprecated — use `EXPLAIN ANALYZE` actual time).
3. Record for every run: `EXPLAIN ANALYZE` text, rows examined (`Handler_read_*` from `SHOW SESSION STATUS`), wall time, estimated cost (`EXPLAIN FORMAT=JSON` → `query_cost`).
4. Drop one index at a time with `ALTER TABLE … DROP INDEX …` to prove it was the cause; keep a table of index sizes.
5. Name indexes `ix_<table>_<columns>`.
