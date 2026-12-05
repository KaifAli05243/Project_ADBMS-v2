# MySQL 8 adaptation notes (RDBMS chosen: MySQL Workbench / MySQL Server)

The brief recommends PostgreSQL but accepts MySQL. Every task still has a MySQL answer, but a few Postgres features must be replaced. Decide and record these in the report (they are legitimate "decisions with evidence").

| Brief requires | PostgreSQL way | MySQL 8.0 way used in this project |
|---|---|---|
| Bulk load | `COPY` | `LOAD DATA LOCAL INFILE` (needs `local_infile=1` on server **and** `OPT_LOCAL_INFILE=1` in Workbench) |
| Plans with timing | `EXPLAIN (ANALYZE, BUFFERS)` | `EXPLAIN ANALYZE` (8.0.18+; no BUFFERS) and `EXPLAIN FORMAT=TREE` / `FORMAT=JSON` (shows cost). Rows scanned come from actual rows in the tree + `SHOW SESSION STATUS LIKE 'Handler_read%'` |
| Window functions, CTE, **recursive CTE** | yes | yes (8.0+) |
| `ROLLUP / CUBE / GROUPING SETS` | all three | **only `GROUP BY … WITH ROLLUP`** (+ `GROUPING()`); CUBE / GROUPING SETS emulated with `UNION ALL` — to be explained in the report |
| Set operations | `UNION/INTERSECT/EXCEPT` | `UNION`; `INTERSECT`/`EXCEPT` only from **8.0.31** ⇒ ⚠️ run `SELECT VERSION();` |
| Partial index | `CREATE INDEX … WHERE` | not supported → indexed generated column or functional index (8.0.13+) |
| Partitioning | declarative | `PARTITION BY RANGE` — but **partition key must be in every unique key**, and FKs are not allowed on partitioned tables (a real integrity-vs-speed trade-off to document in Task 5) |
| Materialised view | `CREATE MATERIALIZED VIEW` | not available → summary table refreshed by stored procedure / `EVENT` (this *is* also our deliberate denormalisation) |
| `CHECK` constraints | yes | enforced from 8.0.16 |
| Triggers | `plpgsql` | `BEFORE/AFTER INSERT/UPDATE` triggers (one per event per table), `SIGNAL SQLSTATE '45000'` for rule violations |
| Isolation levels | READ COMMITTED default | **REPEATABLE READ default**, gap locks; demo uses `SELECT … FOR UPDATE`, lock wait timeout (`innodb_lock_wait_timeout`) and deadlock (error 1213) |
| Median | `percentile_cont` | none → window-function trick (see `profile.sql` P4a) |
| Collation | per-column | database uses `utf8mb4_bin` for staging (exact), `utf8mb4_0900_ai_ci` for final tables (decision logged in Task 3) |

**Please run and send me:** `SELECT VERSION();` and `SHOW VARIABLES LIKE 'innodb_buffer_pool_size';` (needed for Task 5 interpretation).
