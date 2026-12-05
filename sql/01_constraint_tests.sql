-- =====================================================================
-- 01_constraint_tests.sql  -  proves the constraints really fire.  Nothing is saved (ROLLBACK at the end).
-- HOW TO RUN IN WORKBENCH: put the cursor on ONE statement and press Ctrl+Enter, top to bottom, in the SAME tab.
-- (Do not use the "run whole script" button: Workbench stops at the first error.)
-- Each test says what you MUST see.  Red error rows are the GOOD outcome for tests marked ERROR.
-- =====================================================================
USE iati_pk;
START TRANSACTION;

-- T0  valid parent rows.  EXPECTED: success (1 row affected each)
INSERT INTO organisation (org_key, org_ref, canonical_name, is_publisher) VALUES ('TEST-ORG-1','TEST-ORG-1','Test Publisher',1);
SET @org := LAST_INSERT_ID();
INSERT INTO activity (source_seq, iati_identifier, reporting_org_id, title, status_code, default_currency)
VALUES (900001,'TEST-ACT-1',@org,'Test activity',2,'USD');
SET @act := LAST_INSERT_ID();

-- T0b derived scope flag: scope_basis drives is_pakistan_scope.   EXPECTED: before = 0, after = 1
SELECT activity_id, scope_basis, is_pakistan_scope FROM activity WHERE activity_id=@act;
UPDATE activity SET scope_basis='country' WHERE activity_id=@act;
SELECT activity_id, scope_basis, is_pakistan_scope FROM activity WHERE activity_id=@act;

-- T1  UNIQUE: same iati_identifier twice.            EXPECTED: ERROR 1062 Duplicate entry 'TEST-ACT-1' for key 'activity.uq_activity_identifier'
INSERT INTO activity (source_seq, iati_identifier, reporting_org_id, title, status_code) VALUES (900002,'TEST-ACT-1',@org,'dup',2);

-- T2  FK: unknown status code.                       EXPECTED: ERROR 1452 Cannot add or update a child row (fk_activity_status)
INSERT INTO activity (source_seq, iati_identifier, reporting_org_id, title, status_code) VALUES (900003,'TEST-ACT-2',@org,'bad status',99);

-- T3  CHECK: tied status must be 3, 4 or 5.          EXPECTED: ERROR 3819 Check constraint 'ck_activity_tied' is violated
INSERT INTO activity (source_seq, iati_identifier, reporting_org_id, title, status_code, default_tied_status_code) VALUES (900004,'TEST-ACT-3',@org,'bad tied',2,7);

-- T4  NOT NULL / CHECK: blank title.                 EXPECTED: ERROR 3819 Check constraint 'ck_activity_title' is violated
INSERT INTO activity (source_seq, iati_identifier, reporting_org_id, title, status_code) VALUES (900005,'TEST-ACT-4',@org,'   ',2);

-- T5  CHECK with escape hatch: budget end < start.   EXPECTED: first = ERROR 3819 (ck_budget_period); second = success
INSERT INTO activity_budget (activity_id, period_start, period_end, amount, currency_code, is_date_suspect)
VALUES (@act,'2024-06-30','2024-01-01',1000,'USD',0);
INSERT INTO activity_budget (activity_id, period_start, period_end, amount, currency_code, is_date_suspect)
VALUES (@act,'2024-06-30','2024-01-01',1000,'USD',1);

-- T6  CHECK: latitude out of range, and lat without lon.   EXPECTED: both ERROR 3819 (ck_loc_lat / ck_loc_pair)
INSERT INTO activity_location (activity_id, latitude, longitude) VALUES (@act, 95.0, 70.0);
INSERT INTO activity_location (activity_id, latitude, longitude) VALUES (@act, 33.7, NULL);

-- T7  valid location + generated column.             EXPECTED: success; then in_pk_bbox = 1 (Islamabad is inside the box)
INSERT INTO activity_location (activity_id, latitude, longitude, is_coord_suspect) VALUES (@act, 33.6844000, 73.0479000, 0);
SELECT location_id, latitude, longitude, in_pk_bbox FROM activity_location WHERE activity_id=@act;

-- T8  FK: unknown currency, then NOT NULL currency.  EXPECTED: ERROR 1452 (fk_tx_currency); ERROR 1048 Column 'currency_code' cannot be null
INSERT INTO aid_transaction (activity_id, tx_type_code, tx_date, amount, currency_code) VALUES (@act,3,'2024-03-31',500,'XXX');
INSERT INTO aid_transaction (activity_id, tx_type_code, tx_date, amount, currency_code) VALUES (@act,3,'2024-03-31',500,NULL);

-- T9  valid transactions + generated tx_year; negative amount is allowed (reversal).   EXPECTED: success, then tx_year = 2024
INSERT INTO aid_transaction (activity_id, tx_type_code, tx_date, amount, currency_code) VALUES (@act,2,'2024-01-15',1000,'USD');
INSERT INTO aid_transaction (activity_id, tx_type_code, tx_date, amount, currency_code) VALUES (@act,3,'2024-03-31',400,'USD');
INSERT INTO aid_transaction (activity_id, tx_type_code, tx_date, amount, currency_code) VALUES (@act,3,'2024-04-30',-50,'USD');
SELECT tx_id, tx_type_code, tx_date, tx_year, amount FROM aid_transaction WHERE activity_id=@act;

-- T10 generated columns cannot be written.           EXPECTED: ERROR 3105 The value specified for generated column 'tx_year' is not allowed
INSERT INTO aid_transaction (activity_id, tx_type_code, tx_date, amount, currency_code, tx_year) VALUES (@act,3,'2024-05-31',1,'USD',1999);

-- T11 CHECK: percentage must be 0-100 (source has 104.5).  EXPECTED: ERROR 3819 (ck_asector_pct)
INSERT INTO ref_sector (vocabulary_code, sector_code, sector_name) VALUES ('1','99999','Test sector');
INSERT INTO activity_sector (activity_id, vocabulary_code, sector_code, percentage) VALUES (@act,'1','99999',104.5);

-- T12 composite PK: same sector twice for one activity.    EXPECTED: first success; second ERROR 1062
INSERT INTO activity_sector (activity_id, vocabulary_code, sector_code, percentage) VALUES (@act,'1','99999',100);
INSERT INTO activity_sector (activity_id, vocabulary_code, sector_code, percentage) VALUES (@act,'1','99999',50);

-- T13 summary table: derived delivery_rate.          EXPECTED: delivery_rate = 0.3500  (disbursed 350 / committed 1000)
INSERT INTO activity_financial_summary (activity_id, n_transactions, usd_commitment, usd_disbursement) VALUES (@act,3,1000,350);
SELECT activity_id, usd_commitment, usd_disbursement, delivery_rate FROM activity_financial_summary WHERE activity_id=@act;

-- T14 ON DELETE CASCADE: deleting the activity removes its children.
--     EXPECTED: before = (3 tx, 1 budget, 1 location, 1 sector); after = all 0
SELECT (SELECT COUNT(*) FROM aid_transaction  WHERE activity_id=@act) tx, (SELECT COUNT(*) FROM activity_budget WHERE activity_id=@act) bud,
       (SELECT COUNT(*) FROM activity_location WHERE activity_id=@act) loc, (SELECT COUNT(*) FROM activity_sector WHERE activity_id=@act) sec;
DELETE FROM activity WHERE activity_id=@act;
SELECT (SELECT COUNT(*) FROM aid_transaction  WHERE activity_id=@act) tx, (SELECT COUNT(*) FROM activity_budget WHERE activity_id=@act) bud,
       (SELECT COUNT(*) FROM activity_location WHERE activity_id=@act) loc, (SELECT COUNT(*) FROM activity_sector WHERE activity_id=@act) sec;

-- T15 RESTRICT: an organisation that is still referenced cannot be deleted.   (re-create a referenced row first)
INSERT INTO activity (source_seq, iati_identifier, reporting_org_id, title, status_code) VALUES (900010,'TEST-ACT-5',@org,'restrict test',2);
-- EXPECTED: ERROR 1451 Cannot delete or update a parent row (fk_activity_reporting_org)
DELETE FROM organisation WHERE org_id=@org;

-- CLEAN UP: undo everything above.  EXPECTED afterwards: 0 rows
ROLLBACK;
SELECT COUNT(*) AS leftover_test_rows FROM activity WHERE iati_identifier LIKE 'TEST-ACT-%';
