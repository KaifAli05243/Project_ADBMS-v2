# Rebuild Order — build the whole database from scratch (Task 3 deliverable)

**Goal:** a stranger with MySQL 8.0.46, Python 3.9+ and the original XML can rebuild the identical database. Every step is a numbered script; nothing is edited by hand.

## Prerequisites
| Need | Check |
|---|---|
| MySQL Server 8.0.16+ (tested target 8.0.46), Workbench | `SELECT VERSION();` |
| `local_infile` enabled on server and client | `SHOW VARIABLES LIKE 'local_infile';` → ON; Workbench connection → Advanced → `OPT_LOCAL_INFILE=1` |
| Account allowed to create functions | root; otherwise `SET GLOBAL log_bin_trust_function_creators = 1;` |
| Python 3.9+ with `pandas`, `tabulate` | `pip install pandas tabulate` |
| Original file | `IATI_Dataset_-_Pakistan.xml` (≈294 MB), licence and download date recorded in `profiling/profiling_report.md` |

## Steps
| # | Action | Tool | Result you must see |
|---|---|---|---|
| 1 | `python etl/00_xml_to_csv.py IATI_Dataset_-_Pakistan.xml csv_out` | terminal | 11 CSVs + `shred_manifest.csv`; 11,163 activities, 330,095 transactions |
| 2 | Run `sql/01_ddl.sql` (v2) | Workbench | 32 final tables, no red rows |
| 3 | Edit the 11 paths in `sql/02_staging.sql`, run it | Workbench | last grid: `n = expected` on all 11 lines |
| 4 | `sql/profile.sql` (optional, Task 1 evidence) | Workbench | values match the `EXPECTED` comments |
| 5 | Run `sql/03_transform.sql` | Workbench | final line `transform finished`; 3–10 minutes |
| 6 | Run `sql/03_verify.sql` block by block | Workbench | V1 26×PASS · V2 `NOTHING LOST SILENTLY` · V3/V4/V5 PASS |
| 7 | Export `etl_transformation_log` (V12) as `transformation_log.csv` | Workbench grid → Export | 60 rows |
| 8 | *(Task 4)* `sql/04_queries.sql`, `sql/05_views.sql` | | |
| 9 | *(Task 5)* `sql/06_indexes.sql`, `07_partitions.sql`, `08_matviews.sql` — **after** the load | | |
| 10 | *(Task 6)* `sql/09_triggers.sql`, `10_concurrency.sql` | | |
| 11 | *(Task 7)* `sql/11_eda_queries.sql`, `python charts.py` | | |

## Rules that make the rebuild reproducible
- `01_ddl.sql` drops and recreates **only** final tables; `02_staging.sql` only `stg_*`; `03_transform.sql` empties and refills the final tables. Any script can be re-run alone.
- Order matters once: **DDL → staging load → transform**. Indexes beyond the primary/unique/foreign keys are created *after* the load (Task 5) so the load is fast and the before/after measurement is clean.
- The only non-SQL step is the shredder (MySQL `LOAD XML` cannot read nested XML). It performs no cleaning: every value reaches `stg_*` exactly as in the XML (rules S1–S3 in `docs/data_dictionary.md`).
- Row counts are proved at each hand-over: shredder manifest → staging (`02_staging.sql` last query) → final (`etl_row_reconciliation`, V2).

## If something fails
| Symptom | Fix |
|---|---|
| Error 2068 / 3948 on `LOAD DATA` | enable `local_infile` (server and client), reconnect |
| Error 2013 "Lost connection" during load/transform | Workbench → Preferences → SQL Editor → DBMS connection read timeout = 0 |
| Error 1419 creating functions | `SET GLOBAL log_bin_trust_function_creators = 1;` |
| Error 1175 on UPDATE | `SET SQL_SAFE_UPDATES = 0;` (the script already does this per session) |
| Error 1267 "Illegal mix of collations" | send the statement; a text comparison needs an explicit `COLLATE` |
| V2 shows `PROBLEM` | `raw_rows <> staging_rows` → staging load incomplete: re-run the failing `LOAD DATA` |
### Task 6: Triggers and Procedures
- **Final Step:** Run `sql/09_triggers.sql` **LAST**, *after* `03_verify.sql`. 
  *Reason:* The triggers depend on the final `activity_financial_summary` table being fully populated and verified. Running them before the data is loaded will cause them to miss historical updates.