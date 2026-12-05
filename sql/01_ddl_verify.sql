-- =====================================================================
-- 01_ddl_verify.sql  -  run AFTER 01_ddl.sql.  Screenshot each result for the report (Checkpoint 1 evidence).
-- Run one statement at a time (Ctrl+Enter).
-- =====================================================================
USE iati_pk;

-- V1. Tables per layer.   EXPECTED: 15 ref_*, 14 core, 3 etl_*  (stg_* = 11 more if 02_staging.sql was run)
SELECT CASE WHEN TABLE_NAME LIKE 'ref\_%'  THEN '1 reference'
            WHEN TABLE_NAME LIKE 'etl\_%'  THEN '3 etl control'
            WHEN TABLE_NAME LIKE 'stg\_%'  THEN '4 staging'
            ELSE '2 core' END AS layer, COUNT(*) AS n_tables
FROM information_schema.TABLES WHERE TABLE_SCHEMA='iati_pk' AND TABLE_TYPE='BASE TABLE'
GROUP BY layer ORDER BY layer;

-- V2. Foreign keys with their delete rule.   EXPECTED: 37 rows
SELECT rc.TABLE_NAME AS child_table, kcu.COLUMN_NAME AS child_column,
       rc.REFERENCED_TABLE_NAME AS parent_table, kcu.REFERENCED_COLUMN_NAME AS parent_column,
       rc.DELETE_RULE, rc.CONSTRAINT_NAME
FROM information_schema.REFERENTIAL_CONSTRAINTS rc
JOIN information_schema.KEY_COLUMN_USAGE kcu
  ON kcu.CONSTRAINT_SCHEMA = rc.CONSTRAINT_SCHEMA AND kcu.CONSTRAINT_NAME = rc.CONSTRAINT_NAME AND kcu.TABLE_NAME = rc.TABLE_NAME
WHERE rc.CONSTRAINT_SCHEMA='iati_pk'
ORDER BY rc.TABLE_NAME, rc.CONSTRAINT_NAME, kcu.ORDINAL_POSITION;

-- V3. CHECK constraints with their rule.   EXPECTED: 26 rows
SELECT tc.TABLE_NAME, cc.CONSTRAINT_NAME, cc.CHECK_CLAUSE
FROM information_schema.CHECK_CONSTRAINTS cc
JOIN information_schema.TABLE_CONSTRAINTS tc
  ON tc.CONSTRAINT_SCHEMA = cc.CONSTRAINT_SCHEMA AND tc.CONSTRAINT_NAME = cc.CONSTRAINT_NAME
WHERE cc.CONSTRAINT_SCHEMA='iati_pk' AND tc.CONSTRAINT_TYPE='CHECK'
ORDER BY tc.TABLE_NAME, cc.CONSTRAINT_NAME;

-- V4. Primary / unique keys.   (one row per key column)
SELECT TABLE_NAME, CONSTRAINT_NAME, GROUP_CONCAT(COLUMN_NAME ORDER BY ORDINAL_POSITION) AS key_columns
FROM information_schema.KEY_COLUMN_USAGE
WHERE TABLE_SCHEMA='iati_pk' AND (CONSTRAINT_NAME='PRIMARY' OR CONSTRAINT_NAME LIKE 'uq\_%') AND TABLE_NAME NOT LIKE 'stg\_%'
GROUP BY TABLE_NAME, CONSTRAINT_NAME ORDER BY TABLE_NAME, CONSTRAINT_NAME;

-- V5. Generated (derived) columns.   EXPECTED (6 rows): is_pakistan_scope, alias_md5, tx_year, in_pk_bbox, delivery_rate, unexplained_rows
SELECT TABLE_NAME, COLUMN_NAME, COLUMN_TYPE, GENERATION_EXPRESSION
FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='iati_pk' AND EXTRA LIKE '%GENERATED%' ORDER BY TABLE_NAME;

-- V6. Seed rows per code list.   EXPECTED: status 6, tx_type 13, org_type 16, role 4, date_type 4,
--     collaboration 7, flow 10, aid 15, finance 5, currency 4, country 1, code_alias 22
SELECT 'ref_activity_status' t, COUNT(*) n FROM ref_activity_status UNION ALL
SELECT 'ref_transaction_type', COUNT(*) FROM ref_transaction_type UNION ALL
SELECT 'ref_organisation_type', COUNT(*) FROM ref_organisation_type UNION ALL
SELECT 'ref_organisation_role', COUNT(*) FROM ref_organisation_role UNION ALL
SELECT 'ref_activity_date_type', COUNT(*) FROM ref_activity_date_type UNION ALL
SELECT 'ref_collaboration_type', COUNT(*) FROM ref_collaboration_type UNION ALL
SELECT 'ref_flow_type', COUNT(*) FROM ref_flow_type UNION ALL
SELECT 'ref_aid_type', COUNT(*) FROM ref_aid_type UNION ALL
SELECT 'ref_finance_type', COUNT(*) FROM ref_finance_type UNION ALL
SELECT 'ref_currency', COUNT(*) FROM ref_currency UNION ALL
SELECT 'ref_country', COUNT(*) FROM ref_country UNION ALL
SELECT 'ref_code_alias', COUNT(*) FROM ref_code_alias;

-- V7. Baseline index inventory (indexes InnoDB created for PK/UNIQUE/FK).  This is the "BEFORE" state for Task 5.
SELECT TABLE_NAME, INDEX_NAME, NON_UNIQUE, GROUP_CONCAT(COLUMN_NAME ORDER BY SEQ_IN_INDEX) AS index_columns
FROM information_schema.STATISTICS
WHERE TABLE_SCHEMA='iati_pk' AND TABLE_NAME NOT LIKE 'stg\_%'
GROUP BY TABLE_NAME, INDEX_NAME, NON_UNIQUE ORDER BY TABLE_NAME, INDEX_NAME;
