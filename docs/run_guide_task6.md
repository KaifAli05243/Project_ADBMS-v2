# run_guide_task6.md — how to run Task 6 (Group 04, Section B)

Files: `09_triggers.sql` · `09_trigger_tests.sql` · `10_concurrency.sql` · `concurrency_demo.md` (template)
Order: Part 1 triggers → Part 2 trigger tests → Part 3 concurrency demo → Part 4 report → Part 5 commits.

## Part 1 — create the triggers (5 min)
1. Workbench → open `09_triggers.sql` → click the **lightning bolt once** (whole script). It creates 1 audit table, 1 procedure, 7 triggers.
2. Two result grids appear at the end. Screenshot both:
   - 7 triggers listed (`trg_activity_ai`, `trg_activity_au`, `trg_tx_ad`, `trg_tx_ai`, `trg_tx_au`, `trg_tx_bi`, `trg_tx_bu`).
   - `0` and `0` (every activity has a summary row, none out of date).
3. If the second grid is not 0/0, send me the numbers: it means the Task 3 summary load differs from the fact table.

## Part 2 — prove the triggers work (10 min)
1. Open `09_trigger_tests.sql`. Use **ONE tab** only.
2. Run each statement separately: cursor on it → **Ctrl+Enter**. Never the lightning bolt.
3. Statements marked `SHOW` need a screenshot. T1–T5: summary values B → B+1000 → B+1500 → type change → back to B. T6: audit row (old 2, new 5).
4. **T7 and T9 must fail** with `ERROR 1644 ... TR1 ...` — the red error IS the proof the rule works. Screenshot the error text.
5. Run `ROLLBACK;` then T11: leftover counts all 0 and status back to 2.
6. If a statement behaves differently from "EXPECTED", stop and send me the output.

## Part 3 — the two-session concurrency demo (30–45 min)
1. Open **two** Command Prompt windows (or two Workbench query tabs). In each: connect to `iati_pk`:
   `"C:\Program Files\MySQL\MySQL Server 8.0\bin\mysql.exe" -u root -p iati_pk`  (adjust the path to your install).
2. Mark the windows **A** and **B** (arrange them side by side).
3. In either: run STEP 0 of `10_concurrency.sql` (setup) and screenshot `demo_ids`.
4. In both windows run `SELECT CONNECTION_ID();` — the two numbers must be different.
5. Follow `10_concurrency.sql` strictly top to bottom: Scenario 1a, 1b, then 2a, 2b, then 3a, 3b. Each line says `[A]` or `[B]`: paste it into that window only.
6. Where it says WAIT, the statement hangs on purpose — do not press Ctrl+C; switch to the other window and continue.
7. After every step, paste/screenshot the output into `concurrency_demo.md` under "Observed".
8. Scenario 3: run `SHOW ENGINE INNODB STATUS\G` and copy the *LATEST DETECTED DEADLOCK* section.
9. Finish with the CLEAN UP block (deletes `DEMO-CONC-*` rows, restores the summary, drops `demo_ids`).
10. Total of screenshots: about 12–15; name them `screenshots/task6/s1a_*.png` etc.

Tips: in `mysql` the prompt returns immediately except for WAIT steps; use `SET SESSION innodb_lock_wait_timeout` exactly as in the script or you will wait 50 seconds. If you see `ERROR 1213` in window A instead of B, simply swap the roles of A and B for the rest of that scenario.

## Part 4 — finish the report file
1. Fill every ⚠️ in `concurrency_demo.md` (versions, IDs, observed outputs, deadlock text).
2. If an observed result differs from expected, write one sentence on why.
3. Add 3 lines to `rebuild_order.md`: `09_triggers.sql` runs LAST (after `03_verify.sql`); `09_trigger_tests.sql` and `10_concurrency.sql` are optional demos.

## Part 5 — commit
| Commit | Files | Member |
|---|---|---|
| Task 6: triggers, procedure, audit table | `09_triggers.sql` | 1 |
| Task 6: trigger tests and screenshots | `09_trigger_tests.sql`, `screenshots/task6/t*.png` | 2 |
| Task 6: concurrency script | `10_concurrency.sql` | 3 |
| Task 6: concurrency narrative with real output | `concurrency_demo.md`, `screenshots/task6/s*.png` | 1 |

## Troubleshooting
| Symptom | Cause / fix |
|---|---|
| `ERROR 1419 ... SUPER privilege and binary logging` | Run as `root`, or `SET GLOBAL log_bin_trust_function_creators = 1;` |
| `ERROR 1442 Can't update table 'aid_transaction' in stored function/trigger` | Send me the full message (a trigger must not change its own table) |
| Test T2 summary does not change | Trigger missing: run the `SHOW TRIGGERS` evidence from Part 1 |
| `unknown column`, `table doesn't exist` | Wrong database: run `USE iati_pk;` |
| The WAIT statement returns at once | You are using one session for both windows: check `CONNECTION_ID()` |
| `sys.innodb_lock_waits` not found | Use `SELECT * FROM performance_schema.data_lock_waits;` instead |
| Workbench stops a script at the first error | Expected: run statement-by-statement (Ctrl+Enter) |
