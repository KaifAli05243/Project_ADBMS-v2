# Task 6: Concurrency, Triggers, and Transactions Demonstration

## Environment
- **DBMS**: MySQL 8.0.46 (InnoDB)
- **Default Isolation Level**: REPEATABLE-READ
- **Default Lock Wait Timeout**: 50 seconds
- **Setup**: Two separate Command Prompt sessions (Session A and Session B) connected to `iati_pk`.

---

## Scenario 1: Isolation Levels (Repeatable Read vs Read Committed)
**Goal**: Prove how MySQL's default isolation level prevents non-repeatable reads.

### 1A: REPEATABLE READ (Default)
1. **Session A** starts a transaction and reads `activity_financial_summary` for `act1`. (Records: V0, N0).
2. **Session B** inserts a new transaction into `aid_transaction` for `act1` and commits automatically.
3. **Session A** runs the exact same `SELECT` query again.
   - **Result**: Session A sees the exact same numbers (V0, N0). It does not see B's new row because the snapshot was taken at the start of the transaction. 
4. **Session A** runs `COMMIT` and then runs the `SELECT` again.
   - **Result**: Session A now sees the updated numbers (V0 + 1000, N0 + 1). 

### 1B: READ COMMITTED
1. **Session A** changes isolation to `READ COMMITTED` and starts a transaction.
2. **Session A** reads the summary table (sees V1).
3. **Session B** inserts a new transaction and commits.
4. **Session A** runs the `SELECT` again inside the *same* transaction.
   - **Result**: Session A sees V1 + 500. This is a **non-repeatable read** (allowed under `READ COMMITTED`).

---

## Scenario 2: Lock Wait (The "Hot Row" Problem)
**Goal**: Demonstrate how the denormalised `activity_financial_summary` table causes lock contention when two sessions try to update the same activity.

### 2A: Lock Wait Timeout
1. **Session A** runs `SELECT * FROM activity_financial_summary ... FOR UPDATE`, acquiring an exclusive lock on the `act1` summary row.
2. **Session B** tries to insert a new transaction for `act1`. Because an `AFTER INSERT` trigger must update the summary row, Session B hangs and waits for Session A to release the lock.
3. **Resolution**: Session A runs `COMMIT`, releasing the lock. Session B's insert instantly completes successfully.

### 2B: Lock Wait Error (Timeout)
1. **Session A** again locks the `act1` summary row.
2. **Session B** sets `innodb_lock_wait_timeout = 5` and tries to insert.
3. **Result**: After 5 seconds, Session B throws an error: `ERROR 1205 (HY000): Lock wait timeout exceeded; try restarting transaction`. The transaction is rolled back.

---

## Scenario 3: Deadlock and its Resolution
**Goal**: Demonstrate a classic deadlock caused by conflicting lock orders, and how to fix it.

### 3A: The Deadlock
1. **Session A** updates the summary row for `act1` (locks Row 1).
2. **Session B** updates the summary row for `act2` (locks Row 2).
3. **Session A** tries to update `act2` (starts waiting for Session B).
4. **Session B** tries to update `act1` (starts waiting for Session A).
   - **Result**: InnoDB detects the circular wait and immediately kills one transaction. In our test, Session B failed with `ERROR 1213 (40001): Deadlock found when trying to get lock; try restarting transaction`.

#### Evidence (from `SHOW ENGINE INNODB STATUS`)
The following is the exact output captured from the `LATEST DETECTED DEADLOCK` section, proving the transactions were deadlocked on the `activity_financial_summary` table:

```text
------------------------
LATEST DETECTED DEADLOCK
------------------------
*** (1) TRANSACTION:
TRANSACTION 8278, ACTIVE 46 sec starting index read
mysql tables in use 2, locked 2
LOCK WAIT 5 lock struct(s), heap size 1128, 4 row lock(s)
MySQL thread id 43, OS thread handle 5624, query id 528287355 localhost ::1 root updating
UPDATE activity_financial_summary SET n_transactions = n_transactions WHERE activity_id = (SELECT act2 FROM demo_ids)

*** (1) HOLDS THE LOCK(S):
RECORD LOCKS space id 227 page no 5 n bits 256 index PRIMARY of table `iati_pk`.`activity_financial_summary` trx id 8278 lock_mode X

*** (1) WAITING FOR THIS LOCK TO BE GRANTED:
RECORD LOCKS space id 227 page no 5 n bits 256 index PRIMARY of table `iati_pk`.`activity_financial_summary` trx id 8278 lock_mode X

*** (2) TRANSACTION:
TRANSACTION 8279, ACTIVE 34 sec starting index read
mysql tables in use 2, locked 2
LOCK WAIT 5 lock struct(s), heap size 1128, 4 row lock(s)
MySQL thread id 44, OS thread handle 18504, query id 528287358 localhost ::1 root updating
UPDATE activity_financial_summary SET n_transactions = n_transactions WHERE activity_id = (SELECT act1 FROM demo_ids)

*** (2) HOLDS THE LOCK(S):
RECORD LOCKS space id 227 page no 5 n bits 256 index PRIMARY of table `iati_pk`.`activity_financial_summary` trx id 8279 lock_mode X

*** (2) WAITING FOR THIS LOCK TO BE GRANTED:
RECORD LOCKS space id 227 page no 5 n bits 256 index PRIMARY of table `iati_pk`.`activity_financial_summary` trx id 8279 lock_mode X

*** WE ROLL BACK TRANSACTION (2)