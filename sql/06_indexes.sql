-- =====================================================================
-- 06_indexes.sql | Task 5 | IATI Pakistan (iati_pk, MySQL 8)
-- Candidate indexes tested in perf_experiments.sql. Section A lists them all (documentation / manual tests).
-- Section B is the FINAL set: create ONLY the ones your own measurements showed as HELPED (>=30% faster).
-- Indexes that did not help stay in Section A as negative evidence and are NOT created in Section B.
-- Run one statement at a time in Workbench. Naming rule: ix_<table>_<purpose>.
-- =====================================================================
USE iati_pk;

-- ---------------------------------------------------------------------
-- A. CANDIDATES (what was tested, and what each was expected to do)
-- ---------------------------------------------------------------------
-- A1 IX3 low-selectivity pair. Expected NOT to help: USD is about half of all rows, so the optimizer prefers other paths.
CREATE INDEX ix_tx_cur_type ON aid_transaction (currency_code, tx_type_code);
-- A2 IX2 as planned in Task 2. Leading column tx_year helps ranges, but the index is not covering (amount, activity_id missing).
CREATE INDEX ix_tx_year_type_cur ON aid_transaction (tx_year, tx_type_code, currency_code);
-- A3 Covering index for "USD disbursement-style" aggregates (Q2, Q4, Q6, Q9). Equality columns first, range column (tx_year) next,
--    then the columns the query only READS (activity_id for the join, amount for SUM) so no table row is touched.
CREATE INDEX ix_tx_disb_cover ON aid_transaction (tx_type_code, currency_code, is_date_suspect, tx_year, activity_id, amount);
-- A4 IX1 as planned in Task 2 (activity first).
CREATE INDEX ix_tx_act_type_date ON aid_transaction (activity_id, tx_type_code, tx_date);
-- A5 Better order for the LEAD/window query: type first (equality), then activity, then date = already in PARTITION/ORDER BY order.
CREATE INDEX ix_tx_type_act_date_cov ON aid_transaction (tx_type_code, activity_id, tx_date, is_date_suspect, tx_year);

-- Remove a candidate (needed to prove that exactly this index caused a change):
-- DROP INDEX ix_tx_cur_type ON aid_transaction;

-- ---------------------------------------------------------------------
-- B. FINAL SET  -  ⚠️ FILL IN after reading before_after_table.md. Expected winners are listed; delete any that did not help.
-- ---------------------------------------------------------------------
-- CREATE INDEX ix_tx_disb_cover        ON aid_transaction (tx_type_code, currency_code, is_date_suspect, tx_year, activity_id, amount);
-- CREATE INDEX ix_tx_type_act_date_cov ON aid_transaction (tx_type_code, activity_id, tx_date, is_date_suspect, tx_year);
-- ANALYZE TABLE aid_transaction;

-- ---------------------------------------------------------------------
-- C. EVIDENCE QUERIES (screenshot for the report)
-- ---------------------------------------------------------------------
SELECT INDEX_NAME, NON_UNIQUE, GROUP_CONCAT(COLUMN_NAME ORDER BY SEQ_IN_INDEX) AS index_columns
FROM information_schema.STATISTICS
WHERE TABLE_SCHEMA = 'iati_pk' AND TABLE_NAME = 'aid_transaction'
GROUP BY INDEX_NAME, NON_UNIQUE ORDER BY INDEX_NAME;

SELECT TABLE_NAME, ROUND(DATA_LENGTH/1048576,1) AS data_mb, ROUND(INDEX_LENGTH/1048576,1) AS index_mb
FROM information_schema.TABLES WHERE TABLE_SCHEMA = 'iati_pk' AND TABLE_NAME NOT LIKE 'stg\_%' ORDER BY DATA_LENGTH DESC;
