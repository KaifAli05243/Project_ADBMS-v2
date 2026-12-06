# concurrency_demo.md — Task 6 (Group 04, Section B — IATI Pakistan, Dataset 17)

Engine: InnoDB (MySQL 8) · script: `10_concurrency.sql` · two sessions, A and B · MySQL version ⚠️ · date ⚠️
> Paste the REAL output (screenshot or text) under every "Observed" line. The "Expected" text is what the script should produce; if yours differs, explain why — that is also a finding.

## 1. Why this demo exists (plain English)
Many people can write to the same database at once. The database must stop them corrupting each other's work **without** making everyone wait forever. Three things can happen: a session sees stale or changing data (isolation), a session has to wait for a lock held by another, or two sessions wait for each other (deadlock). Our design adds one more risk: the summary table `activity_financial_summary` is updated by a trigger on every transaction insert, so all writers of one activity compete for **one summary row** (a "hot row").

## 2. Setup
| Item | Value |
|---|---|
| Session A | `CONNECTION_ID()` = ⚠️ |
| Session B | `CONNECTION_ID()` = ⚠️ (must differ) |
| Default isolation | REPEATABLE READ (`SELECT @@transaction_isolation`) |
| Lock wait timeout | 50 s default (`@@innodb_lock_wait_timeout`); lowered per session in the demo |
| Demo activities | act1 = ⚠️, act2 = ⚠️ (from `demo_ids`) |

## 3. Scenario 1 — isolation levels
**Question:** if another user commits while my transaction is open, do I see it?

### 1a REPEATABLE READ (MySQL default)
| Step | Session | Statement | Expected | Observed |
|---|---|---|---|---|
| 1 | A | `START TRANSACTION; SELECT usd_disbursement…` | value **V0** | ⚠️ |
| 2 | B | `INSERT … 1000 USD … ` (autocommit) | 1 row affected; trigger updates the summary | ⚠️ |
| 3 | A | same SELECT again | **still V0** (snapshot) | ⚠️ |
| 4 | A | `COUNT(*) … tx_ref='DEMO-CONC-1'` | **0** (no phantom row) | ⚠️ |
| 5 | A | `COMMIT;` then SELECT | **V0 + 1000** | ⚠️ |

**Explanation:** under REPEATABLE READ InnoDB fixes a snapshot at A's first read (MVCC, multi-version concurrency control). Later commits by B are invisible until A starts a new transaction. Result: repeatable, consistent reads; cost: A may work with data that is already out of date.

### 1b READ COMMITTED
| Step | Session | Statement | Expected | Observed |
|---|---|---|---|---|
| 1 | A | `SET SESSION TRANSACTION ISOLATION LEVEL READ COMMITTED; START TRANSACTION; SELECT…` | value **V1** | ⚠️ |
| 2 | B | insert 500 USD | 1 row affected | ⚠️ |
| 3 | A | same SELECT, same transaction | **V1 + 500** (changed!) | ⚠️ |

**Explanation:** READ COMMITTED takes a fresh snapshot for every statement, so A sees B's commit at once — a **non-repeatable read**. Fresher data, but a report that reads the same number twice can get two answers.

| | REPEATABLE READ | READ COMMITTED |
|---|---|---|
| Non-repeatable read | prevented | possible |
| Phantom rows (plain SELECT) | prevented in InnoDB | possible |
| Locking | uses gap/next-key locks for locking reads and writes (more blocking) | record locks only (less blocking) |
| Best for | multi-step reports needing a consistent view | short OLTP updates, high concurrency |

## 4. Scenario 2 — lock wait on the hot summary row
**Question:** what happens when two people record payments for the same project at the same moment?

### 2a wait, then success
| Step | Session | Statement | Expected | Observed |
|---|---|---|---|---|
| 1 | A | `START TRANSACTION; SELECT … FROM activity_financial_summary … FOR UPDATE` | row returned; A holds an exclusive lock | ⚠️ |
| 2 | B | `START TRANSACTION; INSERT INTO aid_transaction …` (same activity) | **hangs** — the AFTER INSERT trigger needs A's locked row | ⚠️ |
| 3 | A | `SELECT … FROM sys.innodb_lock_waits` | 1 row: B waiting, A blocking, `wait_age_secs` growing | ⚠️ |
| 4 | A | `COMMIT;` | lock released | ⚠️ |
| 5 | B | (INSERT finishes) `COMMIT;` | 1 row affected; no error | ⚠️ |

### 2b wait, then timeout
| Step | Session | Statement | Expected | Observed |
|---|---|---|---|---|
| 1 | A | lock the row again (`FOR UPDATE`) | | ⚠️ |
| 2 | B | `SET innodb_lock_wait_timeout=5; INSERT …` | after 5 s: **ERROR 1205 (HY000): Lock wait timeout exceeded; try restarting transaction** | ⚠️ |
| 3 | B | `SELECT COUNT(*) … 'DEMO-CONC-4'` | **0** — the failed statement was undone | ⚠️ |
| 4 | B/A | `ROLLBACK;` / `COMMIT;` | | ⚠️ |

**Resolution / design lesson:** locks are held until COMMIT, so (1) keep transactions short and never leave one open waiting for a person, (2) on error 1205 roll back and retry, (3) the denormalised summary row makes all writers of one activity queue up — the price of the fast reads measured in Task 5. Alternatives: refresh the summary in batches, or drop the trigger and use the summary table refresh procedure from Task 5 (`08_matviews.sql`).

## 5. Scenario 3 — deadlock
| Step | Session | Statement | Expected | Observed |
|---|---|---|---|---|
| 1 | A | lock summary row of act1 (UPDATE) | OK | ⚠️ |
| 2 | B | lock summary row of act2 (UPDATE) | OK | ⚠️ |
| 3 | A | UPDATE act2's row | waits for B | ⚠️ |
| 4 | B | UPDATE act1's row | **ERROR 1213 (40001): Deadlock found when trying to get lock; try restarting transaction** | ⚠️ |
| 5 | A | `COMMIT;` | A's UPDATE had completed after the victim was rolled back | ⚠️ |

Paste the *LATEST DETECTED DEADLOCK* block of `SHOW ENGINE INNODB STATUS` here: ⚠️ (it names the two transactions, the locks each held and waited for, and "WE ROLL BACK TRANSACTION (n)").

**Why it happened:** A holds 1 and wants 2; B holds 2 and wants 1 — a cycle. InnoDB detects cycles and rolls back one transaction (the victim) so the other can finish; no data is damaged.
**Fix (3b):** make every transaction lock rows in the same order (ascending `activity_id`). Then the second session only waits and no cycle can form. Also keep a retry loop for error 1213 in application code.

## 6. Link to the triggers (Task 6 part 1)
- Trigger writes happen **inside the caller's transaction**: if B rolls back, the summary change rolls back too (proved by `ROLLBACK` in `09_trigger_tests.sql` T11).
- That is why scenario 2 blocks B inside the trigger, and why trigger-maintained summaries reduce write concurrency.
- Triggers are not fired by FK cascades; deleting an activity removes its transactions and summary row silently.

## 7. Conclusions for a decision-maker
1. Readers and writers rarely block each other (MVCC), so reports can run while data loads.
2. Two people updating the same project at once will queue; a lost update cannot happen.
3. Rare deadlocks are normal in any busy database; the application must retry.
4. Choose REPEATABLE READ for reports (consistent), READ COMMITTED for write-heavy workloads.

## 8. Limits
Single-machine demo with two clients; real systems have many sessions and network delays. Timings are illustrative. `innodb_rollback_on_timeout` was left at its default (OFF): a timeout rolls back only the failing statement, not the whole transaction.
