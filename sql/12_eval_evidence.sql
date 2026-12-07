-- =====================================================================
-- 12_eval_evidence.sql | Task 8 | evidence queries for critical_evaluation.md (iati_pk, MySQL 8)
-- Run ONE query at a time (Ctrl+Enter), screenshot the result, and copy the real numbers into critical_evaluation.md
-- (replace the "raw file" numbers marked ⚠️CONFIRM if yours differ - post-ETL numbers are the ones to quote in the report).
-- =====================================================================
USE iati_pk;

-- E1 COVERAGE OVER TIME: how many publishers and transactions per year? (raw file: 19 publishers in 2005 -> peak 159 in 2019 -> 119 in 2025)
SELECT t.tx_year AS yr, COUNT(*) AS n_transactions, COUNT(DISTINCT a.reporting_org_id) AS n_publishers
FROM aid_transaction t JOIN activity a ON a.activity_id = t.activity_id
WHERE t.tx_year BETWEEN 2005 AND 2026 AND t.is_date_suspect = 0
GROUP BY t.tx_year ORDER BY t.tx_year;

-- E2 THE 2020 SPIKE: which publishers explain 37,875 transactions in 2020 vs 23,209 in 2021 (raw file)?
SELECT o.canonical_name, SUM(t.tx_year = 2020) AS tx_2020, SUM(t.tx_year = 2021) AS tx_2021, SUM(t.tx_year = 2022) AS tx_2022
FROM aid_transaction t JOIN activity a ON a.activity_id = t.activity_id JOIN organisation o ON o.org_id = a.reporting_org_id
WHERE t.tx_year IN (2020, 2021, 2022)
GROUP BY o.org_id, o.canonical_name ORDER BY tx_2020 DESC LIMIT 8;

-- E3 SCOPE: why is each activity "Pakistan"? (rules R80-R84: country 6,890 | tx_country 1,569 | location 748 | title 160 | none 1,667)
SELECT scope_basis, COUNT(*) AS n_activities, ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct FROM activity GROUP BY scope_basis ORDER BY n_activities DESC;

-- E4 CURRENCY COVERAGE OF DISBURSEMENTS: what share does our USD-only rule keep? (raw file: about 44 percent of type-3 transactions)
SELECT currency_code, COUNT(*) AS n_disbursements, ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_of_disbursement_tx,
       ROUND(SUM(amount) / 1e6, 0) AS native_amount_millions
FROM aid_transaction WHERE tx_type_code = 3 AND is_date_suspect = 0
GROUP BY currency_code ORDER BY n_disbursements DESC LIMIT 8;

-- E5 CODING CHANGES: humanitarian flag missing by year (raw file: 93 percent in 2010, 82 percent in 2016, 90 percent in 2020, 63 percent in 2026)
SELECT tx_year AS yr, COUNT(*) AS n_tx, SUM(is_humanitarian IS NULL) AS flag_missing,
       ROUND(100 * SUM(is_humanitarian IS NULL) / COUNT(*), 1) AS pct_missing
FROM aid_transaction WHERE tx_year BETWEEN 2010 AND 2026 AND is_date_suspect = 0 GROUP BY tx_year ORDER BY tx_year;

-- E6 CODING CHANGES: first year each transaction type is used (newer types should start late)
SELECT t.tx_type_code, tt.label, MIN(t.tx_year) AS first_year, COUNT(*) AS n
FROM aid_transaction t JOIN ref_transaction_type tt ON tt.tx_type_code = t.tx_type_code
WHERE t.is_date_suspect = 0 GROUP BY t.tx_type_code, tt.label ORDER BY t.tx_type_code;

-- E7 CODING CLEAN-UP THE ETL HAD TO DO (copy the rows into section 2.4 of the report)
SELECT rule_code, problem, rows_affected FROM etl_transformation_log
WHERE rule_code IN ('R10','R11','R12','R13','R14','R15','R16','R17','R18','R19','R20','R26','R70') ORDER BY rule_code;

-- E8 DOUBLE COUNTING INDICATORS (raw file: only 26 percent of USD disbursements name a receiver ref, 4.6 percent go to another publisher)
SELECT COUNT(*) AS n_usd_disbursements,
       SUM(t.receiver_org_id IS NOT NULL) AS with_receiver,
       ROUND(100 * SUM(t.receiver_org_id IS NOT NULL) / COUNT(*), 1) AS pct_with_receiver,
       SUM(ro.is_publisher = 1 AND t.receiver_org_id <> a.reporting_org_id) AS to_other_publisher,
       ROUND(100 * SUM(ro.is_publisher = 1 AND t.receiver_org_id <> a.reporting_org_id) / COUNT(*), 1) AS pct_to_other_publisher
FROM aid_transaction t
JOIN activity a ON a.activity_id = t.activity_id
LEFT JOIN organisation ro ON ro.org_id = t.receiver_org_id
WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0;

-- E9 INCOMING-FUNDS MIRROR ROWS (types 1 and 11 repeat money another publisher already reported as outgoing)
SELECT SUM(tx_type_code IN (1, 11)) AS incoming_rows, COUNT(*) AS all_rows, ROUND(100 * SUM(tx_type_code IN (1, 11)) / COUNT(*), 1) AS pct_incoming
FROM aid_transaction;

-- E10 REPORTING LAG / FRESHNESS: when were activities last updated? (raw file: 6,595 of 11,163 in 2026, 1,416 without a stamp)
SELECT YEAR(last_updated_at) AS last_updated_year, COUNT(*) AS n_activities FROM activity GROUP BY YEAR(last_updated_at) ORDER BY last_updated_year;

-- E11 GEOGRAPHY: coordinate availability and precision
SELECT COUNT(*) AS n_locations, SUM(latitude IS NOT NULL) AS with_coordinates, SUM(latitude IS NOT NULL AND in_pk_bbox = 1) AS inside_pakistan_box,
       SUM(latitude IS NULL) AS without_coordinates, SUM(is_coord_suspect = 1) AS suspect_coordinates
FROM activity_location;

-- E12 PRIVACY CHECK 1: no personal-contact column exists anywhere in the final schema. EXPECTED: 0 rows
SELECT TABLE_NAME, COLUMN_NAME FROM information_schema.COLUMNS
WHERE TABLE_SCHEMA = 'iati_pk' AND TABLE_NAME NOT LIKE 'stg\_%'
  AND (COLUMN_NAME LIKE '%email%' OR COLUMN_NAME LIKE '%phone%' OR COLUMN_NAME LIKE '%person%' OR COLUMN_NAME LIKE '%contact%');

-- E13 PRIVACY CHECK 2: e-mail addresses that leaked into free text. EXPECTED: 0 (if not 0, report the count in section 3.1 and decide whether to mask)
SELECT (SELECT COUNT(*) FROM activity WHERE title REGEXP '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+[.][A-Za-z]{2,}' OR description REGEXP '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+[.][A-Za-z]{2,}') AS activities_with_email_in_text,
       (SELECT COUNT(*) FROM organisation WHERE canonical_name REGEXP '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+[.][A-Za-z]{2,}') AS organisations_with_email_in_name;

-- E14 WHAT WE DID NOT LOAD: what the ETL dropped on purpose (R90, R91 in transformation_rules.md): contact-info 11,196 | results 18,371 | documents 28,170 | planned disbursements 4,831
SELECT rule_code, problem, rows_affected FROM etl_transformation_log WHERE rule_code IN ('R90','R91') ORDER BY rule_code;
