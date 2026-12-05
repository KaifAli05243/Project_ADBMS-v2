-- =====================================================================
-- profile.sql   (MySQL 8.0+)     Task 1 - Data Understanding and Profiling
-- Run AFTER 02_staging.sql.  Read-only: it never changes stg_* tables.
-- Sections:  P1 inventory | P2 generic column profile | P3 duplicates |
--            P4 numeric/date ranges | P5 top-20 categorical | P6 anomaly checks A01..A20
-- "EXPECTED" comments = values obtained by an independent pandas run on the full
-- 294 MB file (same shredded CSVs). If your MySQL result differs, investigate -
-- a difference means a load problem (encoding, quoting, truncation) or a SQL bug.
-- Blank rule used everywhere:  NULLIF(TRIM(col),'')  -> blank/whitespace = missing
-- =====================================================================
USE iati_pk;
SET SESSION group_concat_max_len = 1000000;

-- ---------------------------------------------------------------------
-- P1. FILE / TABLE INVENTORY  (row counts + approximate size)
-- ---------------------------------------------------------------------
SELECT TABLE_NAME AS staging_table,
       TABLE_ROWS AS approx_rows,                    -- InnoDB estimate; exact counts in 02_staging.sql
       ROUND(DATA_LENGTH/1024/1024,1)  AS data_mb,
       ROUND(INDEX_LENGTH/1024/1024,1) AS index_mb
FROM information_schema.TABLES
WHERE TABLE_SCHEMA = 'iati_pk' AND TABLE_NAME LIKE 'stg\_%'
ORDER BY TABLE_ROWS DESC;

-- ---------------------------------------------------------------------
-- P2. GENERIC COLUMN PROFILE  (type, NULL %, distinct, min, max)  for ANY stg_ table
--     usage:  CALL sp_profile_columns('stg_transaction');
-- ---------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_profile_columns;
DELIMITER $$
CREATE PROCEDURE sp_profile_columns(IN p_table VARCHAR(64))
BEGIN
  SELECT GROUP_CONCAT(
    CONCAT(
      'SELECT ''', COLUMN_NAME, ''' AS column_name, ''', DATA_TYPE, ''' AS declared_type, ',
      'COUNT(*) AS n_rows, ',
      'SUM(NULLIF(TRIM(`', COLUMN_NAME, '`),'''') IS NULL) AS n_blank, ',
      'ROUND(100*SUM(NULLIF(TRIM(`', COLUMN_NAME, '`),'''') IS NULL)/COUNT(*),2) AS pct_blank, ',
      'COUNT(DISTINCT NULLIF(TRIM(`', COLUMN_NAME, '`),'''')) AS n_distinct, ',
      'LEFT(MIN(NULLIF(TRIM(`', COLUMN_NAME, '`),'''')),60) AS min_val, ',
      'LEFT(MAX(NULLIF(TRIM(`', COLUMN_NAME, '`),'''')),60) AS max_val ',
      'FROM `', p_table, '`')
    ORDER BY ORDINAL_POSITION SEPARATOR ' UNION ALL ')
  INTO @profile_sql
  FROM information_schema.COLUMNS
  WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = p_table;
  PREPARE s FROM @profile_sql; EXECUTE s; DEALLOCATE PREPARE s;
END$$
DELIMITER ;

CALL sp_profile_columns('stg_activity');
CALL sp_profile_columns('stg_transaction');
CALL sp_profile_columns('stg_budget');
CALL sp_profile_columns('stg_sector');
CALL sp_profile_columns('stg_recipient_country');
CALL sp_profile_columns('stg_recipient_region');
CALL sp_profile_columns('stg_participating_org');
CALL sp_profile_columns('stg_location');
CALL sp_profile_columns('stg_activity_date');
CALL sp_profile_columns('stg_related_activity');
CALL sp_profile_columns('stg_policy_marker');

-- ---------------------------------------------------------------------
-- P3. DUPLICATES
-- ---------------------------------------------------------------------
-- P3a  repeated <iati-identifier>   EXPECTED: 67 ids repeated, 129 surplus rows (11,163 rows / 11,034 distinct)
SELECT COUNT(*) AS repeated_ids, SUM(c-1) AS surplus_rows
FROM (SELECT TRIM(iati_identifier) id, COUNT(*) c FROM stg_activity GROUP BY TRIM(iati_identifier) HAVING COUNT(*)>1) x;

SELECT TRIM(iati_identifier) AS iati_identifier, COUNT(*) AS copies,
       MIN(last_updated_datetime) AS first_update, MAX(last_updated_datetime) AS last_update,
       GROUP_CONCAT(DISTINCT reporting_org_name SEPARATOR ' | ') AS reporters
FROM stg_activity GROUP BY TRIM(iati_identifier) HAVING COUNT(*)>1 ORDER BY copies DESC LIMIT 20;

-- P3b  exact duplicate transactions (same activity, type, date, amount, parties, text)
--      EXPECTED: 9,042 surplus rows
SELECT COUNT(*) AS duplicate_groups, SUM(c-1) AS surplus_rows
FROM (SELECT COUNT(*) c FROM stg_transaction
      GROUP BY activity_seq, tx_type_code, tx_date, TRIM(value_amount), provider_ref, receiver_ref, tx_description
      HAVING COUNT(*)>1) x;

-- P3c  non-blank transaction refs reused inside one activity  (EXPECTED: 52,794 rows share a ref)
SELECT SUM(c) AS rows_sharing_a_ref
FROM (SELECT COUNT(*) c FROM stg_transaction WHERE NULLIF(TRIM(tx_ref),'') IS NOT NULL
      GROUP BY activity_seq, TRIM(tx_ref) HAVING COUNT(*)>1) x;

-- P3d  duplicate child rows (EXPECTED to be >0 for sector/org; inspect, do not assume error)
SELECT 'stg_sector' t, COUNT(*) - COUNT(DISTINCT activity_seq, sector_code, vocabulary) AS surplus
FROM stg_sector
UNION ALL SELECT 'stg_participating_org', COUNT(*) - COUNT(DISTINCT activity_seq, org_ref, org_role, LEFT(org_name,100)) FROM stg_participating_org
UNION ALL SELECT 'stg_recipient_country', COUNT(*) - COUNT(DISTINCT activity_seq, country_code) FROM stg_recipient_country;

-- ---------------------------------------------------------------------
-- P4. NUMERIC AND DATE RANGES
-- ---------------------------------------------------------------------
-- P4a transaction value.  EXPECTED: min -115,065,405 ; max 206,539,212,994 (KRW!) ; median ~10,208 ; none non-numeric
SELECT COUNT(*) n,
       SUM(CAST(TRIM(value_amount) AS DECIMAL(20,2)) < 0) AS negative,           -- EXPECTED 27,059
       SUM(CAST(TRIM(value_amount) AS DECIMAL(20,2)) = 0) AS zero_value,         -- EXPECTED 35,501
       MIN(CAST(TRIM(value_amount) AS DECIMAL(20,2))) AS min_v,
       MAX(CAST(TRIM(value_amount) AS DECIMAL(20,2))) AS max_v,
       AVG(CAST(TRIM(value_amount) AS DECIMAL(20,2))) AS mean_v
FROM stg_transaction;

-- median via window function (MySQL has no MEDIAN())
SELECT AVG(v) AS median_value FROM (
  SELECT CAST(TRIM(value_amount) AS DECIMAL(20,2)) v,
         ROW_NUMBER() OVER (ORDER BY CAST(TRIM(value_amount) AS DECIMAL(20,2))) rn,
         COUNT(*) OVER () cnt
  FROM stg_transaction) s
WHERE rn IN (FLOOR((cnt+1)/2), CEIL((cnt+1)/2));

-- P4b transaction dates.  EXPECTED: 0 unparsable; min 1919-06-01; max 2027-03-01; 850 rows < 1990; 2 rows after 2026-12-04
SELECT COUNT(*) n,
       SUM(STR_TO_DATE(tx_date,'%Y-%m-%d') IS NULL) AS unparsable,
       MIN(STR_TO_DATE(tx_date,'%Y-%m-%d')) AS min_d, MAX(STR_TO_DATE(tx_date,'%Y-%m-%d')) AS max_d,
       SUM(STR_TO_DATE(tx_date,'%Y-%m-%d') < '1990-01-01') AS before_1990,
       SUM(STR_TO_DATE(tx_date,'%Y-%m-%d') > '2026-12-04') AS after_file_date
FROM stg_transaction;

-- P4c transactions per year (coverage / missing periods).  EXPECTED 2020: 37,875 ; 2024: 38,430 ; 2026: 19,581
SELECT YEAR(STR_TO_DATE(tx_date,'%Y-%m-%d')) AS yr, COUNT(*) AS n_tx
FROM stg_transaction GROUP BY yr ORDER BY yr;

-- P4d percentages and coordinates
SELECT MIN(CAST(NULLIF(TRIM(percentage),'') AS DECIMAL(14,2))) AS min_pct,
       MAX(CAST(NULLIF(TRIM(percentage),'') AS DECIMAL(14,2))) AS max_pct FROM stg_sector;

-- ---------------------------------------------------------------------
-- P5. TOP-20 FREQUENCY FOR A CATEGORICAL COLUMN
--     usage: CALL sp_top20('stg_activity','activity_status_code');
-- ---------------------------------------------------------------------
DROP PROCEDURE IF EXISTS sp_top20;
DELIMITER $$
CREATE PROCEDURE sp_top20(IN p_table VARCHAR(64), IN p_col VARCHAR(64))
BEGIN
  SET @q = CONCAT('SELECT IFNULL(NULLIF(TRIM(`', p_col, '`),''''),''<BLANK>'') AS value_, COUNT(*) AS n, ',
                  'ROUND(100*COUNT(*)/(SELECT COUNT(*) FROM `', p_table, '`),2) AS pct ',
                  'FROM `', p_table, '` GROUP BY 1 ORDER BY n DESC LIMIT 20');
  PREPARE s FROM @q; EXECUTE s; DEALLOCATE PREPARE s;
END$$
DELIMITER ;

CALL sp_top20('stg_activity','activity_status_code');       -- EXPECTED 4:4498 3:3634 2:2819 1:198 5:9 6:5
CALL sp_top20('stg_activity','hierarchy');                  -- EXPECTED mixed '1','2','01','02','0','3', blank 3,168
CALL sp_top20('stg_activity','humanitarian');               -- EXPECTED mixed 0/1/true/false/blank
CALL sp_top20('stg_activity','default_currency');           -- EXPECTED USD 5485, GBP 1729, EUR 1653, SEK 814, blank 634
CALL sp_top20('stg_activity','reporting_org_type');
CALL sp_top20('stg_activity','reporting_org_name');         -- EXPECTED USAID 1038, FCDO 1033, Sweden 812, GlobalGiving 534
CALL sp_top20('stg_activity','collaboration_type_code');
CALL sp_top20('stg_activity','default_aid_type_code');
CALL sp_top20('stg_activity','default_flow_type_code');
CALL sp_top20('stg_activity','default_finance_type_code');
CALL sp_top20('stg_activity','default_tied_status_code');
CALL sp_top20('stg_transaction','tx_type_code');            -- EXPECTED 4:130912 3:74571 2:51671 1:24735 6:16405 5:16036 11:14180 D:1161 7:283 C:81 9:38 10:14 8:8
CALL sp_top20('stg_transaction','value_currency');          -- EXPECTED USD 165762, blank 112492, GBP 39575, EUR 5925
CALL sp_top20('stg_transaction','finance_type_code');
CALL sp_top20('stg_transaction','aid_type_code');
CALL sp_top20('stg_sector','vocabulary');                   -- EXPECTED 1:14352 99:2860 98:1797 2:1250 blank 796 ...
CALL sp_top20('stg_sector','sector_code');
CALL sp_top20('stg_recipient_country','country_code');      -- EXPECTED PK 6975, AF 643, BD 565, IN 532 ...
CALL sp_top20('stg_participating_org','org_role');          -- EXPECTED 1:17551 4:14582 2:6600 3:4652 'Funding':54 'Implementing':27
CALL sp_top20('stg_participating_org','org_type');
CALL sp_top20('stg_activity_date','date_type');             -- EXPECTED 2:10254 3:9461 1:9228 4:7850 'start-actual':27 'end-actual':23
CALL sp_top20('stg_budget','budget_type');
CALL sp_top20('stg_budget','budget_status');
CALL sp_top20('stg_location','exactness_code');
CALL sp_top20('stg_location','point_srs');                  -- EXPECTED 4 spellings of EPSG:4326 + truncated '...EPSG/0/432'
CALL sp_top20('stg_location','admin_vocab');
CALL sp_top20('stg_policy_marker','marker_code');
CALL sp_top20('stg_policy_marker','significance');

-- ---------------------------------------------------------------------
-- P6. ANOMALY CHECKS  (each row = one finding for profiling_report.md)
-- ---------------------------------------------------------------------
-- A01 activities with no transactions at all                          EXPECTED 963
SELECT 'A01 activities without transactions' AS check_name, COUNT(*) AS n FROM stg_activity WHERE n_transactions = '0'
UNION ALL
-- A02 identifiers with leading/trailing whitespace                    EXPECTED 2
SELECT 'A02 iati_identifier has surrounding whitespace', COUNT(*) FROM stg_activity WHERE iati_identifier <> TRIM(iati_identifier)
UNION ALL
-- A03 titles with surrounding whitespace / blank title                EXPECTED 510 / 1
SELECT 'A03a title has surrounding whitespace', COUNT(*) FROM stg_activity WHERE title <> TRIM(title)
UNION ALL
SELECT 'A03b title blank', COUNT(*) FROM stg_activity WHERE NULLIF(TRIM(title),'') IS NULL
UNION ALL
-- A04 export artefact: the word 'comma' replacing ',' in text         EXPECTED titles 2 ; descriptions 118 ; sector names 129
SELECT 'A04a "comma" artefact in title', COUNT(*) FROM stg_activity WHERE title LIKE '%comma%'
UNION ALL
SELECT 'A04b "comma" artefact in description', COUNT(*) FROM stg_activity WHERE description_first LIKE '%comma%'
UNION ALL
SELECT 'A04c "comma" artefact in sector name', COUNT(*) FROM stg_sector WHERE sector_name LIKE '%comma%'
UNION ALL
-- A05 export artefact: '+![cdata[...]]+' wrapper in sector names     EXPECTED 3,408
SELECT 'A05 cdata wrapper in sector name', COUNT(*) FROM stg_sector WHERE sector_name LIKE '%+![cdata[%'
UNION ALL
-- A06 hierarchy coded inconsistently ('01','02' vs '1','2'), blank     EXPECTED '01':82 '02':96 blank:3168
SELECT 'A06 hierarchy with leading zero (01/02)', COUNT(*) FROM stg_activity WHERE hierarchy IN ('01','02')
UNION ALL
-- A07 mixed boolean spelling in humanitarian                          EXPECTED true 31, false 133
SELECT 'A07 humanitarian spelled true/false', COUNT(*) FROM stg_activity WHERE humanitarian IN ('true','false')
UNION ALL
-- A08 legacy IATI 1.x transaction codes (C, D) and activity-date types as words
SELECT 'A08a legacy letter tx_type codes (C/D/E/IF/IR/LR/R)', COUNT(*) FROM stg_transaction WHERE tx_type_code NOT REGEXP '^[0-9]+$'   -- EXPECTED 1,242
UNION ALL
SELECT 'A08b activity-date type not 1-4', COUNT(*) FROM stg_activity_date WHERE date_type NOT IN ('1','2','3','4')                      -- EXPECTED 50
UNION ALL
SELECT 'A08c participating-org role as word', COUNT(*) FROM stg_participating_org WHERE org_role NOT REGEXP '^[0-9]+$'                  -- EXPECTED 81
UNION ALL
-- A09 transaction currency blank (must inherit activity default)      EXPECTED 112,492 blank ; 0 where activity default also blank
SELECT 'A09a tx currency blank', COUNT(*) FROM stg_transaction WHERE NULLIF(TRIM(value_currency),'') IS NULL
UNION ALL
SELECT 'A09b tx currency blank AND activity default blank', COUNT(*)
FROM stg_transaction t JOIN stg_activity a USING (activity_seq)
WHERE NULLIF(TRIM(t.value_currency),'') IS NULL AND NULLIF(TRIM(a.default_currency),'') IS NULL
UNION ALL
-- A10 implausible dates                                               EXPECTED tx<1990: 850 ; tx future: 2
SELECT 'A10a tx_date before 1990', COUNT(*) FROM stg_transaction WHERE STR_TO_DATE(tx_date,'%Y-%m-%d') < '1990-01-01'
UNION ALL
SELECT 'A10b tx_date after 2026-12-04 (file generation date)', COUNT(*) FROM stg_transaction WHERE STR_TO_DATE(tx_date,'%Y-%m-%d') > '2026-12-04'
UNION ALL
-- A11 placeholder activity dates                                      EXPECTED <1990: 31 ; year 9999: 6 ; year 1900: 5
SELECT 'A11a activity_date before 1990', COUNT(*) FROM stg_activity_date WHERE STR_TO_DATE(iso_date,'%Y-%m-%d') < '1990-01-01'
UNION ALL
SELECT 'A11b activity_date in year 9999', COUNT(*) FROM stg_activity_date WHERE iso_date LIKE '9999-%'
UNION ALL
-- A12 budgets                                                         EXPECTED negative 1,185 ; end<start 54 ; type blank 2,214
SELECT 'A12a negative budget', COUNT(*) FROM stg_budget WHERE CAST(TRIM(value_amount) AS DECIMAL(20,2)) < 0
UNION ALL
SELECT 'A12b budget period_end < period_start', COUNT(*) FROM stg_budget WHERE STR_TO_DATE(period_end,'%Y-%m-%d') < STR_TO_DATE(period_start,'%Y-%m-%d')
UNION ALL
SELECT 'A12c budget type blank', COUNT(*) FROM stg_budget WHERE NULLIF(TRIM(budget_type),'') IS NULL
UNION ALL
-- A13 coordinates:  <pos> is "latitude longitude" in IATI                EXPECTED non-blank 19,808 ; lat out of range 1 ; unparsable 28
SELECT 'A13a location points (non-blank)', COUNT(*) FROM stg_location WHERE NULLIF(TRIM(point_pos),'') IS NOT NULL
UNION ALL
SELECT 'A13b latitude outside -90..90', COUNT(*) FROM stg_location
WHERE NULLIF(TRIM(point_pos),'') IS NOT NULL
  AND ABS(CAST(SUBSTRING_INDEX(TRIM(point_pos),' ',1) AS DECIMAL(12,6))) > 90
UNION ALL
SELECT 'A13c points inside Pakistan bounding box (lat 23.5-37.2, lon 60.8-77.9)', COUNT(*) FROM stg_location      -- EXPECTED 8,074
WHERE NULLIF(TRIM(point_pos),'') IS NOT NULL
  AND CAST(SUBSTRING_INDEX(TRIM(point_pos),' ',1)  AS DECIMAL(12,6)) BETWEEN 23.5 AND 37.2
  AND CAST(SUBSTRING_INDEX(TRIM(point_pos),' ',-1) AS DECIMAL(12,6)) BETWEEN 60.8 AND 77.9
UNION ALL
-- A14 sector percentages not summing to 100 inside one vocabulary     EXPECTED 216 groups (of 9,651 that give percentages)
SELECT 'A14 sector groups (activity+vocabulary) whose % sum is not 100 +-0.5', COUNT(*) FROM (
  SELECT activity_seq, vocabulary, SUM(CAST(NULLIF(TRIM(percentage),'') AS DECIMAL(14,2))) s
  FROM stg_sector WHERE NULLIF(TRIM(percentage),'') IS NOT NULL GROUP BY activity_seq, vocabulary
  HAVING ABS(SUM(CAST(NULLIF(TRIM(percentage),'') AS DECIMAL(14,2))) - 100) > 0.5) z
UNION ALL
-- A15 activities with no Pakistan recipient-country row (multi-country, regional or country given elsewhere)  EXPECTED 4,188
SELECT 'A15 activities with no recipient-country=PK row', COUNT(*) FROM stg_activity a
WHERE NOT EXISTS (SELECT 1 FROM stg_recipient_country c WHERE c.activity_seq = a.activity_seq AND c.country_code = 'PK')
UNION ALL
-- A16 status CLOSED (4) but no actual-end date (type 4)              EXPECTED 372
SELECT 'A16 status=4 (closed) without actual end date', COUNT(*) FROM stg_activity a
WHERE a.activity_status_code = '4'
  AND NOT EXISTS (SELECT 1 FROM stg_activity_date d WHERE d.activity_seq = a.activity_seq AND d.date_type = '4')
UNION ALL
-- A17 currency magnitude trap: non-USD/PKR-scale amounts             EXPECTED 13 rows > 1e10 (KRW)
SELECT 'A17 transactions with value > 10,000,000,000', COUNT(*) FROM stg_transaction WHERE CAST(TRIM(value_amount) AS DECIMAL(20,2)) > 1e10;

-- A18  mixing transaction types double counts money: totals by type, USD only
--      EXPECTED (USD millions): type1 27,289 | type2 61,768 | type3 19,554 | type4 11,673 | type11 29,356
SELECT tx_type_code, COUNT(*) AS n_tx,
       ROUND(SUM(CAST(TRIM(value_amount) AS DECIMAL(20,2)))/1e6,0) AS usd_millions
FROM stg_transaction WHERE TRIM(value_currency) = 'USD' GROUP BY tx_type_code ORDER BY n_tx DESC;

-- A19  orphan check: child rows whose activity_seq has no parent (must be 0)
SELECT 'orphans: transaction' t, COUNT(*) n FROM stg_transaction t LEFT JOIN stg_activity a USING(activity_seq) WHERE a.activity_seq IS NULL
UNION ALL SELECT 'orphans: sector', COUNT(*) FROM stg_sector t LEFT JOIN stg_activity a USING(activity_seq) WHERE a.activity_seq IS NULL
UNION ALL SELECT 'orphans: location', COUNT(*) FROM stg_location t LEFT JOIN stg_activity a USING(activity_seq) WHERE a.activity_seq IS NULL;

-- A20  freshness of each record (reporting timeliness).  EXPECTED blank last_updated: 12.7%
SELECT YEAR(STR_TO_DATE(LEFT(last_updated_datetime,10),'%Y-%m-%d')) AS last_update_year, COUNT(*) AS n_activities
FROM stg_activity GROUP BY last_update_year ORDER BY last_update_year;
