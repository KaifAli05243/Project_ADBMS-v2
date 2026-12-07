-- =====================================================================
-- 09_trigger_tests.sql | Task 6 | proves each trigger fires. Nothing is saved (ROLLBACK at the end).
-- HOW TO RUN: ONE tab, ONE session, top to bottom. Put the cursor on ONE statement and press Ctrl+Enter.
-- Do NOT use the run-all button (Workbench would stop at the first red error, and the errors are expected).
-- Screenshot the result of every statement marked SHOW.  Red error rows are the GOOD outcome where marked ERROR.
-- =====================================================================
USE iati_pk;

-- T0  pick a test activity: in scope, implementation (status 2), has USD transactions
SELECT MIN(a.activity_id) INTO @a
FROM activity a JOIN activity_financial_summary s ON s.activity_id = a.activity_id
WHERE a.status_code = 2 AND a.is_pakistan_scope = 1 AND s.n_usd_transactions > 0;
SELECT @a AS test_activity;

START TRANSACTION;

-- T1 SHOW baseline summary.  Write the numbers down (call them B).
SELECT * FROM activity_financial_summary WHERE activity_id = @a;

-- T2 INSERT a disbursement.  EXPECTED: n_transactions B+1, n_usd_transactions B+1, usd_disbursement B+1000
INSERT INTO aid_transaction (activity_id, tx_type_code, tx_date, amount, currency_code, tx_ref)
VALUES (@a, 3, '2024-06-30', 1000.00, 'USD', 'TEST-TR-1');
SET @tx := LAST_INSERT_ID();
SELECT * FROM activity_financial_summary WHERE activity_id = @a;                       -- SHOW

-- T3 UPDATE the amount.  EXPECTED: usd_disbursement B+1500
UPDATE aid_transaction SET amount = 1500.00 WHERE tx_id = @tx;
SELECT usd_disbursement, usd_commitment, n_transactions FROM activity_financial_summary WHERE activity_id = @a;   -- SHOW

-- T4 UPDATE the type 3 -> 2.  EXPECTED: usd_disbursement back to B, usd_commitment = baseline + 1500
UPDATE aid_transaction SET tx_type_code = 2 WHERE tx_id = @tx;
SELECT usd_disbursement, usd_commitment, n_transactions FROM activity_financial_summary WHERE activity_id = @a;   -- SHOW

-- T5 DELETE it.  EXPECTED: every column equals baseline B again
DELETE FROM aid_transaction WHERE tx_id = @tx;
SELECT * FROM activity_financial_summary WHERE activity_id = @a;                       -- SHOW

-- T6 AUDIT trigger: change status 2 -> 5 (cancelled).  EXPECTED: 1 audit row (old 2, new 5, changed_by = your user)
UPDATE activity SET status_code = 5 WHERE activity_id = @a;
SELECT * FROM audit_activity_status WHERE activity_id = @a;                            -- SHOW

-- T7 BUSINESS RULE: disbursement on the now-cancelled activity.
--    EXPECTED: ERROR 1644 (45000): TR1: a disbursement or expenditure cannot be added to a cancelled activity
INSERT INTO aid_transaction (activity_id, tx_type_code, tx_date, amount, currency_code, tx_ref)
VALUES (@a, 3, '2024-07-31', 500.00, 'USD', 'TEST-TR-2');

-- T8 the rule only blocks types 3 and 4: a commitment (type 2) is still allowed.  EXPECTED: success (1 row affected)
INSERT INTO aid_transaction (activity_id, tx_type_code, tx_date, amount, currency_code, tx_ref)
VALUES (@a, 2, '2024-07-31', 500.00, 'USD', 'TEST-TR-3');

-- T9 same rule on UPDATE: turn that commitment into a disbursement.  EXPECTED: ERROR 1644 (45000) ... TR1 ... changed into ...
UPDATE aid_transaction SET tx_type_code = 3 WHERE tx_ref = 'TEST-TR-3' AND activity_id = @a;

-- T10 consistency of the whole table.  EXPECTED: 0 and 0
SELECT (SELECT COUNT(*) FROM activity a LEFT JOIN activity_financial_summary s ON s.activity_id = a.activity_id
        WHERE s.activity_id IS NULL) AS activities_without_summary,
       (SELECT COUNT(*) FROM (
          SELECT a.activity_id, COUNT(t.tx_id) n,
                 COALESCE(SUM(CASE WHEN t.currency_code='USD' AND t.tx_type_code=3 THEN t.amount END),0) disb,
                 COALESCE(SUM(CASE WHEN t.currency_code='USD' AND t.tx_type_code=2 THEN t.amount END),0) comm
          FROM activity a LEFT JOIN aid_transaction t ON t.activity_id = a.activity_id GROUP BY a.activity_id) x
        JOIN activity_financial_summary s ON s.activity_id = x.activity_id
        WHERE s.n_transactions <> x.n OR s.usd_disbursement <> x.disb OR s.usd_commitment <> x.comm) AS summary_rows_out_of_date;

-- CLEAN UP: undo everything (summary, audit row, test rows all roll back together)
ROLLBACK;

-- T11 EXPECTED after rollback: 0 test rows, 0 audit rows for the test activity, summary equals baseline B
SELECT (SELECT COUNT(*) FROM aid_transaction WHERE tx_ref LIKE 'TEST-TR-%') AS leftover_tx,
       (SELECT COUNT(*) FROM audit_activity_status WHERE activity_id = @a)  AS leftover_audit,
       (SELECT status_code FROM activity WHERE activity_id = @a)            AS status_back_to_2;
