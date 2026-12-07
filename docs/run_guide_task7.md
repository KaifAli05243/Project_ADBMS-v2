# run_guide_task7.md — how to run Task 7 (Group 04, Section B)

Files: `11_eda_queries.sql` (10 result sets) · `charts.py` (draws 10 charts) · `charts/finding_notes.md` (template)

## 0. Prepare (5 min)
1. Tasks 3–5 finished, `iati_pk` loaded (the Task 6 triggers do not matter here).
2. Install the libraries:  `pip install pandas matplotlib mysql-connector-python`
3. Create a folder (e.g. `C:\iati_pk\task7\`) with `11_eda_queries.sql`, `charts.py`, and an empty subfolder `charts`.
   Put `finding_notes.md` inside `charts`.

## 1. Run it (2–5 min)
1. Open Command Prompt in that folder (type `cmd` in the Explorer address bar).
2. `python charts.py --user root --database iati_pk`   (password prompt; typing is hidden). Add `--host`/`--port` if needed.
3. You should see 10 lines like `C1: 21 rows -> charts\C1_time_annual_disbursement.png`.
4. Results:
   - `charts\C1…C10_*.png`  = the 10 images (200 dpi)
   - `eda_out\C1.csv … C10.csv` = the data behind each chart (commit these: proof that SQL produced them)
   - `eda_out\chart_stats.md`  = real numbers to help you write the findings

If one chart says `FAILED` or `EMPTY`, the others still draw. Copy the message and send it to me; re-run just that chart with `--only C6`.

## 2. No Python database access? (Workbench route)
1. In Workbench run each block of `11_eda_queries.sql` (Ctrl+Enter), click **Export** on the result grid → CSV, save as `eda_out\C1.csv`, `C2.csv`, … (exact names).
2. Then run `python charts.py --from-csv`.

## 3. Check the pictures (10 min)
Open every PNG and check: title, both axes labelled with units, legend present, numbers readable, nothing cut off. Sanity checks against Task 4: C1 totals should match Q2, C2 should match Q1, C8 should match Q7.
If something looks wrong (for example a chart with only zeros), send me the PNG and the matching `eda_out\Cn.csv`.

## 4. Write the findings (30–40 min) — your part, nobody can do it for you
1. Open `eda_out\chart_stats.md` and each PNG.
2. In `charts\finding_notes.md`, replace every ⚠️ **Finding** with 1–2 sentences for a non-technical reader: what the chart shows, one number, what it means.
3. If the data contradicts the hypothesis, keep the hypothesis and say so — that is a good finding.
4. Add any caveat you notice.

## 5. Commit
| Commit | Files | Member |
|---|---|---|
| Task 7: EDA SQL | `11_eda_queries.sql` | 1 |
| Task 7: plotting script and data | `charts.py`, `eda_out/*.csv` | 2 |
| Task 7: charts C1–C5 + findings | `charts/C1…C5*.png`, notes | 3 |
| Task 7: charts C6–C10 + findings | `charts/C6…C10*.png`, notes | 1 |

## What the marker looks for
- SQL produces each result set → `11_eda_queries.sql`, `eda_out/*.csv`
- ≥ 8 charts → 10 · ≥ 1 data-quality chart → C5, C7 · ≥ 1 time/geographic chart → C1, C9, C6
- stated question/hypothesis, chart-type justification, labelled axes with units, 1–2 sentence finding → PNG + `finding_notes.md`

## Troubleshooting
| Symptom | Fix |
|---|---|
| `ModuleNotFoundError` | run the `pip install` line again |
| Access denied / can't connect | check `--user`, password, MySQL is running |
| `Unknown column` or `table doesn't exist` | run `USE iati_pk;` once in Workbench; send me the message |
| `C6 EMPTY` | locations have no valid coordinates: run `SELECT COUNT(*) FROM activity_location WHERE in_pk_bbox=1 AND is_coord_suspect=0;` and send me the number |
| `C4 EMPTY` | summary table is empty: re-check Task 6 Part 1 numbers |
| Heatmap or text overlaps | send me the PNG; I will adjust sizes |
| Windows shows odd characters in titles | the PNGs are fine; ignore console glyphs |
