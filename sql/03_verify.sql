-- =====================================================================
-- 03_verify.sql   Task 3 evidence: run AFTER 03_transform.sql.  Run ONE block at a time (Ctrl+Enter) and screenshot each.
-- Every block states what you must see.  'EXPECTED' values come from an independent Python run (etl/03_reference_counts.py).
-- =====================================================================
USE iati_pk;

-- ---------------------------------------------------------------------
-- V1  Unit tests of the cleaning functions.   EXPECTED: every row PASS (26 rows)
-- ---------------------------------------------------------------------
SELECT t.test, t.actual, t.expected, IF(CAST(t.actual AS BINARY) <=> CAST(t.expected AS BINARY), 'PASS', 'FAIL') AS result
FROM (
  SELECT 'fn_clean_text: comma repair' AS test, CAST(fn_clean_text('Social policycomma planning') AS CHAR) AS actual, CAST('Social policy, planning' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_clean_text: keeps 'command'' AS test, CAST(fn_clean_text('The command centre') AS CHAR) AS actual, CAST('The command centre' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_clean_text: cdata wrapper' AS test, CAST(fn_clean_text('+![cdata[Vocational training]]+') AS CHAR) AS actual, CAST('Vocational training' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_clean_name: mask -> NULL' AS test, CAST(fn_clean_name('*****') AS CHAR) AS actual, CAST(NULL AS CHAR) AS expected
UNION ALL
  SELECT 'fn_clean_name: whitespace' AS test, CAST(fn_clean_name(CONCAT('  Oxfam   Novib ', CHAR(10))) AS CHAR) AS actual, CAST('Oxfam Novib' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_org_key: ref' AS test, CAST(fn_org_key(' xm-dac-12-1 ', 'World Bank') AS CHAR) AS actual, CAST('XM-DAC-12-1' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_org_key: name only' AS test, CAST(fn_org_key('', 'Aga Khan Foundation') AS CHAR) AS actual, CAST('NAME:Aga Khan Foundation' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_org_key: nothing' AS test, CAST(fn_org_key(NULL, '*****') AS CHAR) AS actual, CAST(NULL AS CHAR) AS expected
UNION ALL
  SELECT 'fn_code: hierarchy 01' AS test, CAST(fn_code('hierarchy', '01', 1, 5) AS CHAR) AS actual, CAST('1' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_code: hierarchy 0 invalid' AS test, CAST(fn_code('hierarchy', '0', 1, 5) AS CHAR) AS actual, CAST(NULL AS CHAR) AS expected
UNION ALL
  SELECT 'fn_code: legacy D' AS test, CAST(fn_code('transaction_type', 'D', 1, 13) AS CHAR) AS actual, CAST('3' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_code: tied C01 invalid' AS test, CAST(fn_code('tied_status', 'C01', 3, 5) AS CHAR) AS actual, CAST(NULL AS CHAR) AS expected
UNION ALL
  SELECT 'fn_cur: lower case' AS test, CAST(fn_cur('gbp') AS CHAR) AS actual, CAST('GBP' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_cur: USS typo' AS test, CAST(fn_cur('USS') AS CHAR) AS actual, CAST('USD' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_cur: invalid' AS test, CAST(fn_cur('euro') AS CHAR) AS actual, CAST(NULL AS CHAR) AS expected
UNION ALL
  SELECT 'fn_date: 30 Feb invalid' AS test, CAST(fn_date('2020-02-30') AS CHAR) AS actual, CAST(NULL AS CHAR) AS expected
UNION ALL
  SELECT 'fn_date: placeholder is a valid date' AS test, CAST(fn_date('9999-12-31') AS CHAR) AS actual, CAST('9999-12-31' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_dt: offset ignored' AS test, CAST(fn_dt('2024-01-31T08:53:59+00:00') AS CHAR) AS actual, CAST('2024-01-31 08:53:59' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_dt: fraction ignored' AS test, CAST(fn_dt('2026-07-29T07:00:09.03') AS CHAR) AS actual, CAST('2026-07-29 07:00:09' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_num: tab/newline + leading dot' AS test, CAST(fn_num(CONCAT(CHAR(9), '-.06', CHAR(10))) AS CHAR) AS actual, CAST('-0.0600000000000000' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_num: thousands comma invalid' AS test, CAST(fn_num('1,234') AS CHAR) AS actual, CAST(NULL AS CHAR) AS expected
UNION ALL
  SELECT 'fn_pct: 104.5 invalid' AS test, CAST(fn_pct('104.5') AS CHAR) AS actual, CAST(NULL AS CHAR) AS expected
UNION ALL
  SELECT 'fn_pct: rounding' AS test, CAST(fn_pct('33.333') AS CHAR) AS actual, CAST('33.33' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_bool: true' AS test, CAST(fn_bool('true') AS CHAR) AS actual, CAST('1' AS CHAR) AS expected
UNION ALL
  SELECT 'fn_ccode: GLOBAL invalid' AS test, CAST(fn_ccode('GLOBAL') AS CHAR) AS actual, CAST(NULL AS CHAR) AS expected
UNION ALL
  SELECT 'fn_ccode: pk' AS test, CAST(fn_ccode('pk') AS CHAR) AS actual, CAST('PK' AS CHAR) AS expected
) t;


-- ---------------------------------------------------------------------
-- V2  Row-count reconciliation raw -> staging -> final.   EXPECTED: unexplained_rows = 0 on all 11 lines
--     (raw_rows = shred_manifest.csv; staging_rows = loaded; final + rejected must equal staging)
-- ---------------------------------------------------------------------
SELECT source_table, final_table, raw_rows, staging_rows, final_rows, rejected_rows, merged_rows, unexplained_rows,
       IF(raw_rows = staging_rows AND unexplained_rows = 0, 'OK', 'PROBLEM') AS status
FROM etl_row_reconciliation ORDER BY recon_id;
SELECT IF(SUM(ABS(unexplained_rows)) = 0 AND SUM(raw_rows <> staging_rows) = 0, 'NOTHING LOST SILENTLY', 'CHECK RECONCILIATION') AS verdict
FROM etl_row_reconciliation;

-- ---------------------------------------------------------------------
-- V3  Final table sizes vs expected (tolerance in brackets: Unicode upper-casing differs slightly between Python and MySQL)
-- ---------------------------------------------------------------------
SELECT c.tbl, c.actual, c.expected, c.tol, IF(ABS(c.actual - c.expected) <= c.tol, 'PASS', 'CHECK') AS result FROM (
  SELECT 'activity' AS tbl, (SELECT COUNT(*) FROM activity) AS actual, 11034 AS expected, 0 AS tol
UNION ALL
  SELECT 'activity_date' AS tbl, (SELECT COUNT(*) FROM activity_date) AS actual, 36443 AS expected, 0 AS tol
UNION ALL
  SELECT 'activity_org' AS tbl, (SELECT COUNT(*) FROM activity_org) AS actual, 42323 AS expected, 0 AS tol
UNION ALL
  SELECT 'activity_sector' AS tbl, (SELECT COUNT(*) FROM activity_sector) AS actual, 22635 AS expected, 0 AS tol
UNION ALL
  SELECT 'activity_country' AS tbl, (SELECT COUNT(*) FROM activity_country) AS actual, 30807 AS expected, 0 AS tol
UNION ALL
  SELECT 'activity_region' AS tbl, (SELECT COUNT(*) FROM activity_region) AS actual, 2635 AS expected, 0 AS tol
UNION ALL
  SELECT 'activity_policy_marker' AS tbl, (SELECT COUNT(*) FROM activity_policy_marker) AS actual, 21985 AS expected, 0 AS tol
UNION ALL
  SELECT 'activity_relation' AS tbl, (SELECT COUNT(*) FROM activity_relation) AS actual, 50293 AS expected, 0 AS tol
UNION ALL
  SELECT 'activity_budget' AS tbl, (SELECT COUNT(*) FROM activity_budget) AS actual, 53372 AS expected, 0 AS tol
UNION ALL
  SELECT 'activity_location' AS tbl, (SELECT COUNT(*) FROM activity_location) AS actual, 34017 AS expected, 0 AS tol
UNION ALL
  SELECT 'aid_transaction' AS tbl, (SELECT COUNT(*) FROM aid_transaction) AS actual, 327096 AS expected, 0 AS tol
UNION ALL
  SELECT 'activity_financial_summary' AS tbl, (SELECT COUNT(*) FROM activity_financial_summary) AS actual, 11034 AS expected, 0 AS tol
UNION ALL
  SELECT 'organisation' AS tbl, (SELECT COUNT(*) FROM organisation) AS actual, 9560 AS expected, 5 AS tol
UNION ALL
  SELECT 'organisation_alias' AS tbl, (SELECT COUNT(*) FROM organisation_alias) AS actual, 1942 AS expected, 5 AS tol
UNION ALL
  SELECT 'ref_sector' AS tbl, (SELECT COUNT(*) FROM ref_sector) AS actual, 1295 AS expected, 0 AS tol
UNION ALL
  SELECT 'ref_region' AS tbl, (SELECT COUNT(*) FROM ref_region) AS actual, 53 AS expected, 0 AS tol
UNION ALL
  SELECT 'ref_policy_marker' AS tbl, (SELECT COUNT(*) FROM ref_policy_marker) AS actual, 65 AS expected, 0 AS tol
UNION ALL
  SELECT 'ref_currency' AS tbl, (SELECT COUNT(*) FROM ref_currency) AS actual, 25 AS expected, 0 AS tol
UNION ALL
  SELECT 'ref_country' AS tbl, (SELECT COUNT(*) FROM ref_country) AS actual, 215 AS expected, 0 AS tol
UNION ALL
  SELECT 'ref_aid_type' AS tbl, (SELECT COUNT(*) FROM ref_aid_type) AS actual, 28 AS expected, 0 AS tol
UNION ALL
  SELECT 'ref_finance_type' AS tbl, (SELECT COUNT(*) FROM ref_finance_type) AS actual, 16 AS expected, 0 AS tol
UNION ALL
  SELECT 'ref_flow_type' AS tbl, (SELECT COUNT(*) FROM ref_flow_type) AS actual, 10 AS expected, 0 AS tol
) c;


-- ---------------------------------------------------------------------
-- V4  Rejected rows by table and reason vs expected.   EXPECTED: every line PASS (and no other reason appears)
-- ---------------------------------------------------------------------
SELECT e.source_table, e.reason, e.expected, COALESCE(a.n, 0) AS actual, IF(COALESCE(a.n, 0) = e.expected, 'PASS', 'CHECK') AS result
FROM (
  SELECT 'stg_activity_date' AS source_table, 'duplicate' AS reason, 400 AS expected
UNION ALL
  SELECT 'stg_budget' AS source_table, 'duplicate' AS reason, 2489 AS expected
UNION ALL
  SELECT 'stg_participating_org' AS source_table, 'duplicate' AS reason, 1063 AS expected
UNION ALL
  SELECT 'stg_participating_org' AS source_table, 'no organisation identity' AS reason, 80 AS expected
UNION ALL
  SELECT 'stg_policy_marker' AS source_table, 'duplicate' AS reason, 561 AS expected
UNION ALL
  SELECT 'stg_recipient_country' AS source_table, 'duplicate' AS reason, 109 AS expected
UNION ALL
  SELECT 'stg_recipient_country' AS source_table, 'invalid code' AS reason, 22 AS expected
UNION ALL
  SELECT 'stg_recipient_region' AS source_table, 'duplicate' AS reason, 31 AS expected
UNION ALL
  SELECT 'stg_recipient_region' AS source_table, 'missing code' AS reason, 144 AS expected
UNION ALL
  SELECT 'stg_related_activity' AS source_table, 'duplicate' AS reason, 81 AS expected
UNION ALL
  SELECT 'stg_sector' AS source_table, 'duplicate' AS reason, 701 AS expected
UNION ALL
  SELECT 'stg_sector' AS source_table, 'missing code' AS reason, 75 AS expected
UNION ALL
  SELECT 'stg_transaction' AS source_table, 'duplicate' AS reason, 2999 AS expected
UNION ALL
  SELECT 'stg_activity' AS source_table, 'duplicate identifier' AS reason, 129 AS expected
) e
LEFT JOIN (SELECT source_table,
                  CASE WHEN reason LIKE 'duplicate identifier%' THEN 'duplicate identifier' ELSE reason END AS reason, COUNT(*) AS n
           FROM etl_rejected_row GROUP BY source_table, 2) a
  ON a.source_table = e.source_table AND a.reason = e.reason
ORDER BY e.source_table, e.reason;
SELECT source_table, reason, COUNT(*) AS n FROM etl_rejected_row GROUP BY source_table, reason ORDER BY source_table, reason;   -- full list (screenshot)

-- ---------------------------------------------------------------------
-- V5  Transformation log vs expected counts (rule by rule).   EXPECTED: all PASS (R33 +-3, R71/R73/R74 +-5)
-- ---------------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS tmp_expected;
CREATE TEMPORARY TABLE tmp_expected (rule_code VARCHAR(10) PRIMARY KEY, expected BIGINT NOT NULL, tol INT NOT NULL);
INSERT INTO tmp_expected (rule_code, expected, tol) VALUES
  ('R01', 3408, 0),
  ('R02', 33954, 0),
  ('R03', 196, 0),
  ('R04', 510, 0),
  ('R05', 1, 0),
  ('R06', 179, 0),
  ('R10', 1242, 0),
  ('R11', 50, 0),
  ('R12', 81, 0),
  ('R13', 178, 0),
  ('R14', 11, 0),
  ('R15', 4963, 0),
  ('R16', 5, 0),
  ('R17', 24, 0),
  ('R18', 49, 0),
  ('R19', 1, 0),
  ('R20', 7, 0),
  ('R21', 5667, 0),
  ('R22', 219, 0),
  ('R23', 22, 0),
  ('R24', 80, 0),
  ('R25', 61, 0),
  ('R26', 24, 0),
  ('R27', 0, 0),
  ('R30', 120853, 0),
  ('R31', 10629, 0),
  ('R32', 28244, 0),
  ('R33', 100, 3),
  ('R34', 12, 0),
  ('R40', 852, 0),
  ('R41', 11, 0),
  ('R42', 66, 0),
  ('R43', 6450, 0),
  ('R44', 1416, 0),
  ('R50', 29, 0),
  ('R51', 31, 0),
  ('R52', 11705, 0),
  ('R60', 129, 0),
  ('R61', 2999, 0),
  ('R62', 400, 0),
  ('R63', 1063, 0),
  ('R64', 701, 0),
  ('R65', 109, 0),
  ('R66', 31, 0),
  ('R67', 561, 0),
  ('R68', 81, 0),
  ('R69', 2489, 0),
  ('R70', 1942, 0),
  ('R71', 6680, 5),
  ('R72', 320, 0),
  ('R73', 6114, 5),
  ('R74', 9560, 5),
  ('R80', 6890, 0),
  ('R81', 1569, 0),
  ('R82', 748, 0),
  ('R83', 160, 0),
  ('R84', 1667, 0),
  ('R85', 29291, 0),
  ('R90', 11196, 0),
  ('R91', 51372, 0);

SELECT l.rule_code, LEFT(l.problem, 70) AS problem, l.rows_affected AS actual, x.expected, IF(ABS(l.rows_affected - x.expected) <= x.tol, 'PASS', 'CHECK') AS result
FROM etl_transformation_log l JOIN tmp_expected x USING (rule_code) ORDER BY l.log_id;
SELECT COUNT(*) AS rules_logged, SUM(ABS(l.rows_affected - x.expected) > x.tol) AS rules_to_check
FROM etl_transformation_log l JOIN tmp_expected x USING (rule_code);   -- EXPECTED: 60 and 0

-- ---------------------------------------------------------------------
-- V6  Integrity after load (constraints already enforce these; shown as evidence).   EXPECTED: all 0
-- ---------------------------------------------------------------------
SELECT 'transactions without activity' AS check_name, COUNT(*) AS n FROM aid_transaction t LEFT JOIN activity a USING (activity_id) WHERE a.activity_id IS NULL
UNION ALL SELECT 'transactions with unknown currency', COUNT(*) FROM aid_transaction t LEFT JOIN ref_currency c ON c.currency_code = t.currency_code WHERE c.currency_code IS NULL
UNION ALL SELECT 'activities without reporting organisation', COUNT(*) FROM activity a LEFT JOIN organisation o ON o.org_id = a.reporting_org_id WHERE o.org_id IS NULL
UNION ALL SELECT 'sector rows without reference sector', COUNT(*) FROM activity_sector s LEFT JOIN ref_sector r ON r.vocabulary_code = s.vocabulary_code AND r.sector_code = s.sector_code WHERE r.sector_code IS NULL
UNION ALL SELECT 'duplicate identifiers in activity', COUNT(*) - COUNT(DISTINCT iati_identifier) FROM activity
UNION ALL SELECT 'activities left without any source copy rejected/merged mismatch', (SELECT COUNT(*) FROM stg_activity) - (SELECT COUNT(*) FROM activity) - (SELECT COUNT(*) FROM etl_rejected_row WHERE source_table = 'stg_activity')
UNION ALL SELECT 'transactions with NULL currency', COUNT(*) FROM aid_transaction WHERE currency_code IS NULL
UNION ALL SELECT 'residual comma artefact in final text (case-sensitive)', COUNT(*) FROM aid_transaction WHERE REGEXP_LIKE(description, ' ?comma(?!nd|s\\b)', 'c')
UNION ALL SELECT 'residual cdata wrapper in ref_sector', COUNT(*) FROM ref_sector WHERE sector_name LIKE '%+![cdata[%'
UNION ALL SELECT 'latitude/longitude out of range', COUNT(*) FROM activity_location WHERE latitude NOT BETWEEN -90 AND 90 OR longitude NOT BETWEEN -180 AND 180;

-- ---------------------------------------------------------------------
-- V7  Summary table (deliberate denormalisation) vs recomputation from detail.   EXPECTED: 0 mismatches, 11,034 rows
-- ---------------------------------------------------------------------
SELECT COUNT(*) AS summary_rows, (SELECT COUNT(*) FROM activity) AS activities FROM activity_financial_summary;
SELECT COUNT(*) AS mismatching_activities
FROM activity_financial_summary s
LEFT JOIN (SELECT activity_id, COUNT(*) AS n,
                  SUM(CASE WHEN currency_code = 'USD' AND tx_type_code = 3 THEN amount ELSE 0 END) AS d,
                  SUM(CASE WHEN currency_code = 'USD' AND tx_type_code = 2 THEN amount ELSE 0 END) AS c
           FROM aid_transaction GROUP BY activity_id) t ON t.activity_id = s.activity_id
WHERE s.n_transactions <> COALESCE(t.n, 0) OR s.usd_disbursement <> COALESCE(t.d, 0) OR s.usd_commitment <> COALESCE(t.c, 0);

-- ---------------------------------------------------------------------
-- V8  Before / after examples (screenshot for the report)
-- ---------------------------------------------------------------------
SELECT 'BEFORE (stg_sector)' AS stage, sector_name FROM stg_sector WHERE sector_name LIKE '%+![cdata[%' LIMIT 3;
SELECT 'AFTER  (ref_sector)' AS stage, sector_code, sector_name FROM ref_sector WHERE sector_name IS NOT NULL ORDER BY sector_code LIMIT 3;
SELECT 'BEFORE (stg_transaction)' AS stage, LEFT(tx_description, 90) AS text FROM stg_transaction WHERE tx_description REGEXP ' ?comma(?!nd|s\\b)' LIMIT 3;
SELECT 'AFTER  (aid_transaction)' AS stage, LEFT(description, 90) AS text FROM aid_transaction WHERE description LIKE '%, %' LIMIT 3;
SELECT 'BEFORE (stg_transaction type)' AS stage, tx_type_code, COUNT(*) AS n FROM stg_transaction GROUP BY tx_type_code ORDER BY n DESC;
SELECT 'AFTER  (aid_transaction type)' AS stage, tx_type_code, COUNT(*) AS n FROM aid_transaction GROUP BY tx_type_code ORDER BY n DESC;

-- ---------------------------------------------------------------------
-- V9  Business sanity: money by type in USD (native USD + inherited USD) and the outlier flag
--     EXPECTED: USD transactions = 235,572; USD disbursement (type 3) = about 79,563 million
-- ---------------------------------------------------------------------
SELECT t.tx_type_code, y.label, COUNT(*) AS n_tx, ROUND(SUM(t.amount) / 1000000, 0) AS usd_millions
FROM aid_transaction t JOIN ref_transaction_type y USING (tx_type_code)
WHERE t.currency_code = 'USD' GROUP BY t.tx_type_code, y.label ORDER BY t.tx_type_code;
SELECT currency_code, COUNT(*) AS n_outliers, MAX(ABS(amount)) AS largest_abs_amount FROM aid_transaction WHERE is_amount_outlier = 1 GROUP BY currency_code ORDER BY n_outliers DESC;   -- EXPECTED total about 100

-- ---------------------------------------------------------------------
-- V10 Scope decision "keep all and flag".   EXPECTED: country 6,890, tx_country 1,569, location 748, title 160, none 1,667
-- ---------------------------------------------------------------------
SELECT scope_basis, is_pakistan_scope, COUNT(*) AS n_activities FROM activity GROUP BY scope_basis, is_pakistan_scope ORDER BY n_activities DESC;

-- ---------------------------------------------------------------------
-- V11 Organisation clean-up evidence: one donor, many spellings
-- ---------------------------------------------------------------------
SELECT o.org_ref, o.canonical_name, COUNT(a.alias_id) AS spellings_kept_as_alias
FROM organisation o JOIN organisation_alias a ON a.org_id = o.org_id
GROUP BY o.org_id, o.org_ref, o.canonical_name ORDER BY spellings_kept_as_alias DESC LIMIT 10;

-- ---------------------------------------------------------------------
-- V12 Export the transformation log (deliverable transformation_log.csv).  Run, then use the result-grid Export button (CSV).
-- ---------------------------------------------------------------------
SELECT problem, rule_applied AS `rule`, rows_affected AS `rows affected`, reason, rule_code FROM etl_transformation_log ORDER BY log_id;
