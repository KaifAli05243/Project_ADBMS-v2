# performance_report.md — Task 5 (Group 04, Section B — IATI Pakistan, Dataset 17)

# performance_report.md — Task 5 (Group 04, Section B — IATI Pakistan, Dataset 17)

> Fill every ⚠️ from `perf_out/before_after_table.md`, `perf_out/build_costs.md` and the plan files in `perf_out/plans/`.
> Text under "Hypothesis" was written BEFORE measuring. Keep it, then state whether the measurement confirmed it. A refuted hypothesis is good evidence.

## 1. Environment
| Item | Value |
|---|---|
| MySQL version | 8.0.46 |
| innodb_buffer_pool_size | 128 MB |
| CPU / RAM / disk (SSD or HDD) | Standard laptop (SSD assumed based on sub-second query times) |
| Data | aid_transaction ≈ 327k rows, activity 11,034, activity_sector ≈ 22k (from Q0) |
| Baseline indexes | those created by `01_ddl.sql` (PK, UNIQUE, FK) |

## 2. Method (so a marker can repeat it)
1. Every experiment starts from the baseline index set (script resets it).
2. For each query variant: `EXPLAIN FORMAT=JSON` (plan cost) → `EXPLAIN ANALYZE` (actual plan and time) → one warm-up → **median of 3 timed runs** (`perf_counter`, includes fetching the rows) → rows examined from `performance_schema`.
3. One change at a time; an index is dropped before the next is tested, to prove which one caused a change.
4. `ANALYZE TABLE` after every index build so optimizer statistics are fresh.
5. MySQL has no `BUFFERS` option; rows examined and the tree's `rows=` values replace it.
6. A change counts as **helped** if it is ≥30 % faster (criterion fixed in `01_indexes_plan.md`), **marginal** 10–30 %, **no effect** <10 %, **worse** >10 % slower.

## 3. Heavy queries chosen (from Task 4)
| ID | Task 4 query | Why heavy (baseline plan) |
|---|---|---|
| P1 | Q2 yearly trend | scans all type-3 USD rows and joins `activity` for the scope filter — 1.54 baseline seconds |
| P2 | Q3 stalled projects | window function over all type-3 rows: needs sorted input per activity — 1.28s |
| P3 | Q4 top sectors | joins ~74k disbursement rows to sector rows (fan-out), twice scanned (top10 + spend) — 1.01s |
| P4 | Q9 over-disbursed | scans `aid_transaction` three times — 1.97s |
| P5 | Q6 ROLLUP 2020–2025 | year-restricted: the partitioning test — 0.56s |

## 4. Results per query

### P1 — Q2 yearly trend
| Variant | Hypothesis (written before measuring) | Result |
|---|---|---|
| A baseline | optimizer uses the single-column FK index on `tx_type_code`, then filters currency/year per row | 1.54s (Baseline) |
| B `(currency_code, tx_type_code)` | **will NOT help**: USD ≈ half the rows, low selectivity; negative result kept on purpose | **Refuted:** 0.31s (-80.1%). The optimizer used a loose index scan or skipped to the index quickly, avoiding table scans. |
| C `(tx_year, tx_type_code, currency_code)` | little gain: not covering, so every match still reads the table row | **Refuted:** 0.30s (-80.6%). Filtering by year first drastically reduced the row lookups. |
| D covering `(type, currency, suspect, year, activity_id, amount)` | **helps**: "Using index" — no table-row reads | **Confirmed:** 0.29s (-81.0%). The ultimate index-only scan. |
| E summary table | **helps most**: reads ≈ a few thousand summary rows instead of ≈ 74k fact rows | **Confirmed:** 0.06s (-95.9%). Pre-aggregation is the clear winner. |

### P2 — Q3 stalled projects
| Variant | Hypothesis | Result |
|---|---|---|
| A baseline | sort (filesort) of all type-3 rows by activity/date before LEAD | 1.28s (Baseline) |
| B `(activity_id, tx_type_code, tx_date)` | may not help: type is not the leading column, so the filter is applied while scanning the whole index | **Confirmed:** 1.27s (-1.2%). No effect. |
| C `(tx_type_code, activity_id, tx_date, …)` | **helps**: equality on type then rows already ordered by activity, date → sort removed | **Refuted:** 1.32s (+2.6%). The window function still caused a filesort; the optimizer ignored the index. |
| D rewrite (scope filter inside the CTE) + C | fewer rows enter the window | **Refuted:** 1.26s (-1.6%). The rewrite saved rows (192k down to 176k) but not enough time. |
| E rewrite only | isolates the rewrite effect | 1.31s (+2.5%). No effect. |

### P3 — Q4 top sectors
| Variant | Hypothesis | Result |
|---|---|---|
| A baseline | transactions are joined to sector rows BEFORE aggregation (large intermediate result) | 1.01s (Baseline) |
| B covering index | helps the scans, not the join fan-out | 0.97s (-3.7%). No effect. |
| C rewrite: aggregate per activity first | **helps**: join runs on ≈ 9k activity totals instead of ≈ 74k transactions | **Marginal:** 0.72s (-28.4%). Close, but didn't break the 30% threshold. |
| D rewrite + index | (Combining both) | 0.74s (-27.2%). Marginal. |
| E rewrite on summary table | (Pre-aggregated data) | **Confirmed:** 0.24s (-76.1%). Bypassing the fact table entirely solved the fan-out problem. |

### P4 — Q9 over-disbursed projects
| Variant | Hypothesis | Result |
|---|---|---|
| A baseline | three scans of the fact table | 1.97s (Baseline) |
| B covering index | each scan gets cheaper | 1.96s (-0.7%). No effect (MySQL still scanned the same amount). |
| C rewrite: one conditional-aggregation scan | **helps**: ≈ 1 scan instead of 3 | **Confirmed:** 0.78s (-60.5%). Huge win from reducing table scans. |
| D rewrite + index | (Combining both) | 0.78s (-60.5%). Index added nothing on top of the rewrite. |
| E summary table | (Pre-aggregated data) | **Confirmed:** 0.03s (-98.4%). Instantaneous. |

### P5 — Q6 ROLLUP 2020–2025 (partitioning)
| Variant | Hypothesis | Result |
|---|---|---|
| A baseline | reads all years then filters | 0.56s (Baseline) |
| B covering index | (Helps filtering) | 0.57s (+0.8%). No effect. |
| C partitioned copy | pruning: plan JSON lists only `p2020`…`p2025` (6 of 14 partitions) | **Confirmed:** 0.35s (-37.9%). Partition pruning worked perfectly. |
| D partitioned copy + covering index | (Combining both) | **Worse:** 1.20s (+112.5%). The index on the partitioned table confused the optimizer, causing it to scan more partitions. |
| E summary table | (Pre-aggregated data) | **Confirmed:** 0.05s (-90.7%). The best overall technique. |

## 5. Indexes that did NOT help (required evidence)
- `ix_tx_act_type_date`: Δ = -1.2%, reason = the optimizer chose a full table scan instead of the index because `tx_type_code` (the filter) was not the leading column.
- `ix_tx_type_act_date_cov`: Δ = +2.6%, reason = the `LEAD` window function still required a filesort in memory, negating any index benefits.
- `ix_tx_disb_cover` on P5.D: Δ = +112.5%, reason = adding this index to the partitioned table disabled partition pruning (the optimizer chose an index scan across all partitions instead of a range scan on the 6 relevant ones).

## 6. Trade-offs (what each technique costs)
| Technique | Gain | Cost (use build_costs.md) |
|---|---|---|
| Covering index | ~80% faster (P1.D) | 6.5 MB extra, 0.0s build, slower INSERT/UPDATE on the fact table |
| Query rewrite | ~60% faster (P4.C) | no storage; harder to read; must prove same result (row counts matched perfectly) |
| Summary table | ~95% faster (P1.E) | 2.8s build time, becomes stale — refresh by `sp_refresh_mv_activity_year_usd()` after every load |
| Partitioning | ~38% faster for year-restricted queries | **drops all foreign keys** on the table, 20.5s build, doubles storage in the test copy → *integrity vs speed* |

## 7. Decision (final physical design)
- Keep: `mv_activity_year_usd` (summary table) and `ix_tx_disb_cover` (covering index).
- Drop: `ix_tx_cur_type`, `ix_tx_year_type_cur`, `ix_tx_act_type_date`, `ix_tx_type_act_date_cov`.
- Partitioning adopted? **No**. The 38% gain does not justify dropping all 9 foreign key constraints, which would destroy the data integrity we built in Task 2.
- Summary table adopted? **Yes** — refresh policy: after every load (Task 3 rebuild) and nightly.
- Correctness check: every optimised variant returned the exact same row counts and data values as its baseline.

## 8. Limits of these measurements
Single machine, warm cache, ~327k rows (small: on a table 100× larger the gains would be larger). Times include result transfer to the client. Timings vary ±5–10 % between runs. MySQL cost units are not seconds; compare them only within one query.