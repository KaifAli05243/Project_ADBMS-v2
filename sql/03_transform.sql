-- =====================================================================
-- 03_transform.sql     (MySQL 8.0.46)     Task 3 - ETL: stg_* (raw text)  ->  cleaned, typed, normalised tables
-- Project : IATI Aid Activities - Pakistan | Group 04, Section B
-- Run order: 01_ddl.sql (v2) -> 02_staging.sql (already loaded) -> 03_transform.sql -> 03_verify.sql
-- Safe to re-run: it empties the final tables and rebuilds them from stg_* every time.
-- Needs   : root-like account (creates stored functions; if error 1419 run:  SET GLOBAL log_bin_trust_function_creators = 1; )
-- Time    : about 3-10 minutes.  Workbench: Edit > Preferences > SQL Editor > "DBMS connection read timeout" = 0
--
-- PRINCIPLES (Section 6 tension "Fidelity vs Cleanliness")
--   1. Nothing is deleted silently. A bad value becomes NULL + flag, or the row goes to etl_rejected_row.
--   2. Every rule has a code R01..R91; transformation_log lists problem, rule, rows affected, reason.
--   3. Duplicates are MERGED, not discarded: the "latest record wins" for the parent row and the children of
--      every copy are attached to the survivor, then exact duplicates are removed.
--   4. No FX conversion. Amounts keep their own currency (blank currency inherits the activity default).
--   5. Raw text stays untouched in stg_*; the cleaning functions below are the single definition of each rule.
--
-- STRUCTURE
--   STEP 0  setup: row ids on stg_*, helper functions, clean slate, work tables
--   STEP 1  reference data (currencies, countries, aid/finance/flow types)
--   STEP 2  organisations (+ aliases)
--   STEP 3  activities (de-duplicate by identifier, map every source row to a survivor)
--   STEP 4  children: dates, organisations, sectors, countries, regions, markers, relations, budgets, locations, transactions
--   STEP 5  derived values: outlier flag, Pakistan scope, financial summary
--   STEP 6  reconciliation + transformation log
--   STEP 7  clean up work tables
-- =====================================================================
USE iati_pk;
ALTER DATABASE iati_pk CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;   -- new objects default to the accent/case-insensitive collation
SET SESSION SQL_SAFE_UPDATES = 0;                                          -- Workbench "safe updates" would block set-based UPDATEs
SET @file_date = '2026-12-04';        -- generated-datetime of the source file: later dates are "future" (rule R40)
SET @outlier_z = 3;                   -- z-score threshold on log10(|amount|) per currency (rule R33)

-- =====================================================================
-- STEP 0a  give every staging row a stable id (needed to say WHICH row was rejected)
-- =====================================================================
DROP PROCEDURE IF EXISTS sp_add_row_id;
DELIMITER $$
CREATE PROCEDURE sp_add_row_id(IN p_table VARCHAR(64))
BEGIN
  DECLARE has_col INT DEFAULT 0;
  SELECT COUNT(*) INTO has_col FROM information_schema.COLUMNS
   WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = p_table AND COLUMN_NAME = 'stg_row_id';
  IF has_col = 0 THEN
    SET @ddl = CONCAT('ALTER TABLE `', p_table, '` ADD COLUMN stg_row_id INT UNSIGNED NOT NULL AUTO_INCREMENT PRIMARY KEY FIRST');
    PREPARE s FROM @ddl; EXECUTE s; DEALLOCATE PREPARE s;
  END IF;
END$$
DELIMITER ;
CALL sp_add_row_id('stg_activity_date');
CALL sp_add_row_id('stg_participating_org');
CALL sp_add_row_id('stg_sector');
CALL sp_add_row_id('stg_recipient_country');
CALL sp_add_row_id('stg_recipient_region');
CALL sp_add_row_id('stg_policy_marker');
CALL sp_add_row_id('stg_related_activity');
CALL sp_add_row_id('stg_budget');
CALL sp_add_row_id('stg_location');
CALL sp_add_row_id('stg_transaction');

-- =====================================================================
-- STEP 0b  cleaning functions  (one definition per rule; unit-test them with the SELECTs in 03_verify.sql)
-- =====================================================================
DELIMITER $$

DROP FUNCTION IF EXISTS fn_trim$$
CREATE FUNCTION fn_trim(x LONGTEXT) RETURNS LONGTEXT DETERMINISTIC NO SQL
BEGIN   -- trims ALL leading/trailing whitespace (TRIM() alone only removes spaces, not tabs/newlines)
  RETURN REGEXP_REPLACE(x, '^[[:space:]]+|[[:space:]]+$', '', 1, 0, 'c');
END$$

DROP FUNCTION IF EXISTS fn_nz$$
CREATE FUNCTION fn_nz(x LONGTEXT) RETURNS LONGTEXT DETERMINISTIC NO SQL
BEGIN   -- blank / whitespace-only  ->  NULL
  RETURN NULLIF(fn_trim(x), '');
END$$

DROP FUNCTION IF EXISTS fn_clean_text$$
CREATE FUNCTION fn_clean_text(x LONGTEXT) RETURNS LONGTEXT DETERMINISTIC NO SQL
BEGIN   -- R01 strip +![cdata[ ... ]]+ wrapper ; R02 repair 'comma' artefact ; trim
  DECLARE t LONGTEXT;
  SET t = fn_trim(x);
  IF t IS NULL THEN RETURN NULL; END IF;
  SET t = REGEXP_REPLACE(t, '^\\+!\\[cdata\\[(.*)\\]\\]\\+$', '$1', 1, 0, 'cn');
  SET t = REGEXP_REPLACE(t, ' ?comma(?!nd|s\\b)', ',', 1, 0, 'c');       -- keeps real words: command, commander, commas
  RETURN NULLIF(fn_trim(t), '');
END$$

DROP FUNCTION IF EXISTS fn_clean_name$$
CREATE FUNCTION fn_clean_name(x LONGTEXT) RETURNS LONGTEXT DETERMINISTIC NO SQL
BEGIN   -- names/titles: fn_clean_text + collapse inner whitespace + masked values ('*****') -> NULL   (R03)
  DECLARE t LONGTEXT;
  SET t = fn_clean_text(x);
  IF t IS NULL THEN RETURN NULL; END IF;
  SET t = fn_trim(REGEXP_REPLACE(t, '[[:space:]]+', ' ', 1, 0, 'c'));
  IF t REGEXP '^[*]+$' THEN RETURN NULL; END IF;
  RETURN NULLIF(t, '');
END$$

DROP FUNCTION IF EXISTS fn_org_key$$
CREATE FUNCTION fn_org_key(p_ref LONGTEXT, p_name LONGTEXT) RETURNS VARCHAR(200) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin DETERMINISTIC NO SQL
BEGIN   -- identity of an organisation: UPPER(trimmed IATI ref); if no ref -> 'NAME:' + cleaned name; neither -> NULL
  DECLARE r LONGTEXT; DECLARE n LONGTEXT;
  SET r = UPPER(fn_nz(p_ref));
  IF r IS NOT NULL THEN RETURN LEFT(r, 200); END IF;
  SET n = fn_clean_name(p_name);
  IF n IS NOT NULL THEN RETURN CONCAT('NAME:', LEFT(n, 150)); END IF;
  RETURN NULL;
END$$

DROP FUNCTION IF EXISTS fn_alias$$
CREATE FUNCTION fn_alias(p_list VARCHAR(40), p_val LONGTEXT) RETURNS LONGTEXT READS SQL DATA
BEGIN   -- legacy/misspelt code -> canonical code through ref_code_alias (case-insensitive); unknown values pass through
  DECLARE n INT DEFAULT 0; DECLARE c VARCHAR(60);
  IF p_val IS NULL THEN RETURN NULL; END IF;
  SELECT COUNT(*), MAX(canonical_value) INTO n, c FROM ref_code_alias WHERE codelist = p_list AND legacy_value = p_val;
  IF n > 0 THEN RETURN c; END IF;
  RETURN p_val;
END$$

DROP FUNCTION IF EXISTS fn_code$$
CREATE FUNCTION fn_code(p_list VARCHAR(40), x LONGTEXT, lo INT, hi INT) RETURNS INT READS SQL DATA
BEGIN   -- small integer code: alias -> must be 1-5 digits -> must lie in [lo,hi], else NULL
  DECLARE v LONGTEXT; DECLARE n BIGINT;
  SET v = fn_nz(x);
  IF v IS NULL THEN RETURN NULL; END IF;
  IF p_list <> '' THEN SET v = fn_alias(p_list, v); END IF;
  IF v IS NULL THEN RETURN NULL; END IF;
  IF v REGEXP '^[0-9]{1,5}$' THEN
    SET n = CAST(v AS UNSIGNED);
    IF n BETWEEN lo AND hi THEN RETURN n; END IF;
  END IF;
  RETURN NULL;
END$$

DROP FUNCTION IF EXISTS fn_bool$$
CREATE FUNCTION fn_bool(x LONGTEXT) RETURNS TINYINT READS SQL DATA
BEGIN   -- 1/0/true/false -> 1/0, anything else NULL
  DECLARE v LONGTEXT;
  SET v = fn_alias('boolean', fn_nz(x));
  IF v IN ('0','1') THEN RETURN CAST(v AS UNSIGNED); END IF;
  RETURN NULL;
END$$

DROP FUNCTION IF EXISTS fn_cur$$
CREATE FUNCTION fn_cur(x LONGTEXT) RETURNS CHAR(3) READS SQL DATA
BEGIN   -- currency: upper-case, alias (USS->USD), must be 3 letters, else NULL
  DECLARE v LONGTEXT;
  SET v = UPPER(fn_nz(x));
  IF v IS NULL THEN RETURN NULL; END IF;
  SET v = fn_alias('currency', v);
  IF v IS NULL OR v NOT REGEXP '^[A-Z]{3}$' THEN RETURN NULL; END IF;
  RETURN v;
END$$

DROP FUNCTION IF EXISTS fn_ccode$$
CREATE FUNCTION fn_ccode(x LONGTEXT) RETURNS CHAR(2) DETERMINISTIC NO SQL
BEGIN   -- ISO 3166 alpha-2: upper-case, exactly 2 letters, else NULL ('GLOBAL', blank -> NULL)
  DECLARE v LONGTEXT;
  SET v = UPPER(fn_nz(x));
  IF v IS NOT NULL AND v REGEXP '^[A-Z]{2}$' THEN RETURN v; END IF;
  RETURN NULL;
END$$

DROP FUNCTION IF EXISTS fn_aid$$
CREATE FUNCTION fn_aid(x LONGTEXT) RETURNS VARCHAR(10) DETERMINISTIC NO SQL
BEGIN   -- aid-type code: upper-case, 1-10 letters/digits
  DECLARE v LONGTEXT;
  SET v = UPPER(fn_nz(x));
  IF v IS NOT NULL AND v REGEXP '^[A-Z0-9]{1,10}$' THEN RETURN v; END IF;
  RETURN NULL;
END$$

DROP FUNCTION IF EXISTS fn_date$$
CREATE FUNCTION fn_date(x LONGTEXT) RETURNS DATE DETERMINISTIC NO SQL
BEGIN   -- strict ISO date, calendar-checked by hand so STR_TO_DATE can never raise a strict-mode error
  DECLARE v LONGTEXT; DECLARE y INT; DECLARE m INT; DECLARE d INT; DECLARE dim INT;
  SET v = fn_nz(x);
  IF v IS NULL OR v NOT REGEXP '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RETURN NULL; END IF;
  SET y = CAST(LEFT(v,4) AS UNSIGNED);
  SET m = CAST(SUBSTRING(v,6,2) AS UNSIGNED);
  SET d = CAST(SUBSTRING(v,9,2) AS UNSIGNED);
  IF y < 1000 OR m < 1 OR m > 12 OR d < 1 THEN RETURN NULL; END IF;
  SET dim = CASE WHEN m IN (1,3,5,7,8,10,12) THEN 31 WHEN m IN (4,6,9,11) THEN 30
                 WHEN (y % 4 = 0 AND y % 100 <> 0) OR y % 400 = 0 THEN 29 ELSE 28 END;
  IF d > dim THEN RETURN NULL; END IF;
  RETURN STR_TO_DATE(v, '%Y-%m-%d');
END$$

DROP FUNCTION IF EXISTS fn_dt$$
CREATE FUNCTION fn_dt(x LONGTEXT) RETURNS DATETIME DETERMINISTIC NO SQL
BEGIN   -- ISO timestamp: keeps the first 19 characters (fraction and +00:00 offset are ignored - rule R43), or a plain date
  DECLARE v LONGTEXT; DECLARE d DATE; DECLARE hh INT; DECLARE mi INT; DECLARE ss INT;
  SET v = fn_nz(x);
  IF v IS NULL THEN RETURN NULL; END IF;
  SET d = fn_date(LEFT(v,10));
  IF d IS NULL THEN RETURN NULL; END IF;
  IF CHAR_LENGTH(v) >= 19 AND SUBSTRING(v,11,1) IN ('T',' ') AND SUBSTRING(v,12,8) REGEXP '^[0-9]{2}:[0-9]{2}:[0-9]{2}$' THEN
    SET hh = CAST(SUBSTRING(v,12,2) AS UNSIGNED);
    SET mi = CAST(SUBSTRING(v,15,2) AS UNSIGNED);
    SET ss = CAST(SUBSTRING(v,18,2) AS UNSIGNED);
    IF hh < 24 AND mi < 60 AND ss < 60 THEN RETURN TIMESTAMP(d, SUBSTRING(v,12,8)); END IF;
  END IF;
  RETURN CAST(d AS DATETIME);
END$$

DROP FUNCTION IF EXISTS fn_num$$
CREATE FUNCTION fn_num(x LONGTEXT) RETURNS DECIMAL(38,16) DETERMINISTIC NO SQL
BEGIN   -- number text: ALL whitespace removed first (97 amounts carry tabs/newlines), leading-dot forms (.25, -.06) allowed
  DECLARE v LONGTEXT;
  SET v = REGEXP_REPLACE(x, '[[:space:]]', '', 1, 0, 'c');
  IF v IS NULL OR v = '' THEN RETURN NULL; END IF;
  IF v REGEXP '^-?([0-9]+(\\.[0-9]*)?|\\.[0-9]+)$' THEN RETURN CAST(v AS DECIMAL(38,16)); END IF;
  RETURN NULL;
END$$

DROP FUNCTION IF EXISTS fn_pct$$
CREATE FUNCTION fn_pct(x LONGTEXT) RETURNS DECIMAL(6,2) DETERMINISTIC NO SQL
BEGIN   -- percentage 0..100 else NULL (source has -4.5, 104.5, 194.89)
  DECLARE n DECIMAL(38,16);
  SET n = fn_num(x);
  IF n IS NULL OR n < 0 OR n > 100 THEN RETURN NULL; END IF;
  RETURN ROUND(n, 2);
END$$

DELIMITER ;

-- =====================================================================
-- STEP 0c  clean slate (reference seeds from 01_ddl.sql are kept; ETL-added reference rows are removed)
-- =====================================================================
SET FOREIGN_KEY_CHECKS = 0;
TRUNCATE TABLE activity_financial_summary;
TRUNCATE TABLE activity_location;
TRUNCATE TABLE aid_transaction;
TRUNCATE TABLE activity_budget;
TRUNCATE TABLE activity_relation;
TRUNCATE TABLE activity_policy_marker;
TRUNCATE TABLE activity_region;
TRUNCATE TABLE activity_country;
TRUNCATE TABLE activity_sector;
TRUNCATE TABLE activity_org;
TRUNCATE TABLE activity_date;
TRUNCATE TABLE activity;
TRUNCATE TABLE organisation_alias;
TRUNCATE TABLE organisation;
TRUNCATE TABLE ref_sector;
TRUNCATE TABLE ref_region;
TRUNCATE TABLE ref_policy_marker;
TRUNCATE TABLE etl_row_reconciliation;
TRUNCATE TABLE etl_rejected_row;
TRUNCATE TABLE etl_transformation_log;
DELETE FROM ref_aid_type     WHERE is_standard = 0;
DELETE FROM ref_finance_type WHERE is_standard = 0;
DELETE FROM ref_flow_type    WHERE label LIKE 'UNVERIFIED%';
DELETE FROM ref_currency     WHERE currency_code NOT IN ('USD','GBP','EUR','PKR');
DELETE FROM ref_country      WHERE country_code <> 'PK';
SET FOREIGN_KEY_CHECKS = 1;

-- =====================================================================
-- STEP 0d  work tables (wrk_*): normalised copy of each staging table + the reason a row is rejected (NULL = keep)
-- =====================================================================
DROP TABLE IF EXISTS wrk_tx_rank, wrk_tx, wrk_budget, wrk_rel, wrk_pm, wrk_region, wrk_country, wrk_sector,
                     wrk_aorg, wrk_adate, wrk_org_canon, wrk_org_src, wrk_activity, wrk_activity_base;

CREATE TABLE wrk_activity_base (
  activity_seq INT UNSIGNED NOT NULL PRIMARY KEY,
  id_norm      VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  lu           DATETIME NULL,
  n_tx         INT NOT NULL,
  KEY ix_wab_id (id_norm)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE wrk_activity (
  activity_seq INT UNSIGNED NOT NULL PRIMARY KEY,
  id_norm      VARCHAR(300) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  lu           DATETIME NULL,
  n_tx         INT NOT NULL,
  rn           INT NOT NULL,                 -- 1 = survivor of its identifier
  winner_seq   INT UNSIGNED NOT NULL,        -- activity_seq of the survivor
  activity_id  INT UNSIGNED NULL,            -- final activity.activity_id of the survivor (same for every copy)
  KEY ix_wa_winner (winner_seq)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE wrk_org_src (
  org_key      VARCHAR(200)  CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  org_ref      VARCHAR(200)  CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL,
  org_name     VARCHAR(1100) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL,
  org_type     VARCHAR(100)  NULL,
  is_publisher TINYINT NOT NULL,
  KEY ix_wos_key (org_key)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE wrk_org_canon (
  org_key        VARCHAR(200)  CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL PRIMARY KEY,
  org_ref        VARCHAR(200)  CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL,
  canonical_name VARCHAR(1100) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  org_type_code  TINYINT UNSIGNED NULL,
  is_publisher   TINYINT NOT NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE wrk_adate (
  stg_row_id INT UNSIGNED NOT NULL PRIMARY KEY, activity_seq INT UNSIGNED NOT NULL, activity_id INT UNSIGNED NOT NULL,
  type_code TINYINT UNSIGNED NULL, raw_date VARCHAR(40) NULL, date_value DATE NULL, is_placeholder TINYINT NOT NULL,
  reject_reason VARCHAR(40) NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE wrk_aorg (
  stg_row_id INT UNSIGNED NOT NULL PRIMARY KEY, activity_seq INT UNSIGNED NOT NULL, activity_id INT UNSIGNED NOT NULL,
  org_id INT UNSIGNED NULL, role_code TINYINT UNSIGNED NULL, crs VARCHAR(10) NULL, partner_ref VARCHAR(100) NULL,
  reject_reason VARCHAR(40) NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE wrk_sector (
  stg_row_id INT UNSIGNED NOT NULL PRIMARY KEY, activity_seq INT UNSIGNED NOT NULL, activity_id INT UNSIGNED NOT NULL,
  vocab VARCHAR(5) NOT NULL, code VARCHAR(100) NULL, sector_name VARCHAR(1100) NULL, pct DECIMAL(6,2) NULL,
  reject_reason VARCHAR(40) NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE wrk_country (
  stg_row_id INT UNSIGNED NOT NULL PRIMARY KEY, activity_seq INT UNSIGNED NOT NULL, activity_id INT UNSIGNED NOT NULL,
  code CHAR(2) NULL, pct DECIMAL(6,2) NULL, reject_reason VARCHAR(40) NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE wrk_region (
  stg_row_id INT UNSIGNED NOT NULL PRIMARY KEY, activity_seq INT UNSIGNED NOT NULL, activity_id INT UNSIGNED NOT NULL,
  vocab VARCHAR(5) NOT NULL, code VARCHAR(40) NULL, region_name VARCHAR(300) NULL, pct DECIMAL(6,2) NULL,
  reject_reason VARCHAR(40) NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE wrk_pm (
  stg_row_id INT UNSIGNED NOT NULL PRIMARY KEY, activity_seq INT UNSIGNED NOT NULL, activity_id INT UNSIGNED NOT NULL,
  vocab VARCHAR(5) NOT NULL, code VARCHAR(120) NULL, marker_name VARCHAR(400) NULL, signif TINYINT UNSIGNED NULL,
  reject_reason VARCHAR(40) NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE wrk_rel (
  stg_row_id INT UNSIGNED NOT NULL PRIMARY KEY, activity_seq INT UNSIGNED NOT NULL, activity_id INT UNSIGNED NOT NULL,
  related_identifier VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NULL, rtype TINYINT UNSIGNED NULL,
  related_activity_id INT UNSIGNED NULL, reject_reason VARCHAR(40) NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE wrk_budget (
  stg_row_id INT UNSIGNED NOT NULL PRIMARY KEY, activity_seq INT UNSIGNED NOT NULL, activity_id INT UNSIGNED NOT NULL,
  btype TINYINT UNSIGNED NULL, bstatus TINYINT UNSIGNED NULL, pstart DATE NULL, pend DATE NULL,
  amount_raw DECIMAL(38,16) NULL, amount DECIMAL(20,2) NULL, currency CHAR(3) NULL, inherited TINYINT NOT NULL,
  value_date DATE NULL, suspect TINYINT NOT NULL, reject_reason VARCHAR(40) NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE wrk_tx (
  stg_row_id INT UNSIGNED NOT NULL PRIMARY KEY, activity_seq INT UNSIGNED NOT NULL, activity_id INT UNSIGNED NOT NULL,
  is_winner TINYINT NOT NULL, tx_ref VARCHAR(255) NULL, type_code TINYINT UNSIGNED NULL, tx_date DATE NULL,
  amount_raw DECIMAL(38,16) NULL, amount DECIMAL(20,2) NULL, currency CHAR(3) NULL, inherited TINYINT NOT NULL,
  value_date DATE NULL, provider_org_id INT UNSIGNED NULL, receiver_org_id INT UNSIGNED NULL,
  provider_activity_ref VARCHAR(100) NULL, receiver_activity_ref VARCHAR(160) NULL, descr TEXT NULL,
  aid VARCHAR(10) NULL, finance INT NULL, flow INT NULL, tied INT NULL, channel INT NULL, sector VARCHAR(100) NULL,
  country CHAR(2) NULL, humanitarian TINYINT NULL, date_suspect TINYINT NOT NULL, dedup_hash CHAR(32) NOT NULL,
  reject_reason VARCHAR(40) NULL, KEY ix_wtx_hash (dedup_hash)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE wrk_tx_rank (stg_row_id INT UNSIGNED NOT NULL PRIMARY KEY, rn INT NOT NULL)
  ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =====================================================================
-- STEP 1  REFERENCE DATA that the facts depend on (codes seen in the data but not in the seed lists)
-- =====================================================================
INSERT IGNORE INTO ref_currency (currency_code, is_iso_valid)
SELECT DISTINCT x.c, 1 FROM (
  SELECT fn_cur(default_currency) AS c FROM stg_activity
  UNION SELECT fn_cur(value_currency) FROM stg_transaction
  UNION SELECT fn_cur(value_currency) FROM stg_budget) x
WHERE x.c IS NOT NULL;

INSERT IGNORE INTO ref_country (country_code)
SELECT DISTINCT x.c FROM (
  SELECT fn_ccode(country_code) AS c FROM stg_recipient_country
  UNION SELECT fn_ccode(recipient_country_code) FROM stg_transaction) x
WHERE x.c IS NOT NULL;

INSERT IGNORE INTO ref_aid_type (aid_type_code, label, is_standard)
SELECT DISTINCT x.c, NULL, 0 FROM (
  SELECT fn_aid(default_aid_type_code) AS c FROM stg_activity
  UNION SELECT fn_aid(aid_type_code) FROM stg_transaction) x
WHERE x.c IS NOT NULL;

INSERT IGNORE INTO ref_finance_type (finance_type_code, label, is_standard)
SELECT DISTINCT x.c, NULL, 0 FROM (
  SELECT fn_code('', default_finance_type_code, 0, 65535) AS c FROM stg_activity
  UNION SELECT fn_code('', finance_type_code, 0, 65535) FROM stg_transaction) x
WHERE x.c IS NOT NULL;

INSERT IGNORE INTO ref_flow_type (flow_type_code, label)
SELECT DISTINCT x.c, 'UNVERIFIED (observed in data)' FROM (
  SELECT fn_code('', default_flow_type_code, 0, 65535) AS c FROM stg_activity
  UNION SELECT fn_code('', flow_type_code, 0, 65535) FROM stg_transaction) x
WHERE x.c IS NOT NULL;

-- =====================================================================
-- STEP 2  ORGANISATIONS  (one row per identity; every spelling kept as an alias)
-- =====================================================================
INSERT INTO wrk_org_src (org_key, org_ref, org_name, org_type, is_publisher)
SELECT fn_org_key(s.ref, s.nm), UPPER(fn_nz(s.ref)), fn_clean_name(s.nm), fn_nz(s.ty), s.pub
FROM (
  SELECT reporting_org_ref AS ref, reporting_org_name AS nm, reporting_org_type AS ty, 1 AS pub FROM stg_activity
  UNION ALL SELECT org_ref,      org_name,      org_type,      0 FROM stg_participating_org
  UNION ALL SELECT provider_ref, provider_name, provider_type, 0 FROM stg_transaction
  UNION ALL SELECT receiver_ref, receiver_name, receiver_type, 0 FROM stg_transaction
) s
WHERE fn_org_key(s.ref, s.nm) IS NOT NULL;

-- canonical name = most frequent spelling (ties: shortest, then alphabetical); type = most frequent valid type
INSERT INTO wrk_org_canon (org_key, org_ref, canonical_name, org_type_code, is_publisher)
SELECT k.org_key, k.org_ref, COALESCE(nm.org_name, k.org_ref), ty.t, k.pub
FROM (SELECT org_key, MAX(org_ref) AS org_ref, MAX(is_publisher) AS pub FROM wrk_org_src GROUP BY org_key) k
LEFT JOIN (
  SELECT org_key, org_name FROM (
    SELECT org_key, org_name,
           ROW_NUMBER() OVER (PARTITION BY org_key ORDER BY COUNT(*) DESC, CHAR_LENGTH(org_name), org_name) AS rn
    FROM wrk_org_src WHERE org_name IS NOT NULL GROUP BY org_key, org_name) z
  WHERE z.rn = 1) nm ON nm.org_key = k.org_key
LEFT JOIN (
  SELECT org_key, t FROM (
    SELECT org_key, CAST(org_type AS UNSIGNED) AS t,
           ROW_NUMBER() OVER (PARTITION BY org_key ORDER BY COUNT(*) DESC, CAST(org_type AS UNSIGNED)) AS rn
    FROM wrk_org_src
    WHERE org_type REGEXP '^[0-9]{1,3}$' AND CAST(org_type AS UNSIGNED) IN (SELECT org_type_code FROM ref_organisation_type)
    GROUP BY org_key, org_type) z
  WHERE z.rn = 1) ty ON ty.org_key = k.org_key;

INSERT INTO organisation (org_key, org_ref, canonical_name, org_type_code, is_publisher)
SELECT org_key, LEFT(org_ref, 100), canonical_name, org_type_code, is_publisher
FROM wrk_org_canon ORDER BY org_key;

INSERT INTO organisation_alias (org_id, alias_name)
SELECT o.org_id, s.org_name
FROM (SELECT DISTINCT org_key, org_name FROM wrk_org_src WHERE org_name IS NOT NULL) s
JOIN wrk_org_canon c ON c.org_key = s.org_key
JOIN organisation  o ON o.org_key = s.org_key
WHERE s.org_name <> c.canonical_name;

-- =====================================================================
-- STEP 3  ACTIVITIES: identify duplicates, keep the latest record, map EVERY source row to its survivor
-- =====================================================================
INSERT INTO wrk_activity_base (activity_seq, id_norm, lu, n_tx)
SELECT activity_seq, COALESCE(fn_nz(iati_identifier), CONCAT('NO-ID-', activity_seq)),
       fn_dt(last_updated_datetime), CAST(n_transactions AS UNSIGNED)
FROM stg_activity;

INSERT INTO wrk_activity (activity_seq, id_norm, lu, n_tx, rn, winner_seq)
SELECT b.activity_seq, b.id_norm, b.lu, b.n_tx, ROW_NUMBER() OVER w, FIRST_VALUE(b.activity_seq) OVER w
FROM wrk_activity_base b
WINDOW w AS (PARTITION BY b.id_norm ORDER BY b.lu DESC, b.n_tx DESC, b.activity_seq DESC);   -- latest update wins (NULL = oldest)

INSERT INTO activity (source_seq, iati_identifier, reporting_org_id, is_secondary_reporter, title, description,
                      status_code, default_currency, hierarchy_level, is_humanitarian, collaboration_type_code,
                      default_aid_type_code, default_finance_type_code, default_flow_type_code,
                      default_tied_status_code, activity_scope_code, capital_spend_pct, last_updated_at)
SELECT a.activity_seq, w.id_norm, o.org_id, fn_bool(a.reporting_org_secondary),
       COALESCE(LEFT(fn_clean_name(a.title), 600), '(untitled)'),
       fn_clean_text(a.description_first),
       fn_code('', a.activity_status_code, 1, 6),
       fn_cur(a.default_currency),
       fn_code('hierarchy', a.hierarchy, 1, 5),
       fn_bool(a.humanitarian),
       rc.collaboration_type_code,
       fn_aid(a.default_aid_type_code),
       fn_code('', a.default_finance_type_code, 0, 65535),
       rf.flow_type_code,
       fn_code('tied_status', a.default_tied_status_code, 3, 5),
       fn_code('', a.activity_scope_code, 1, 8),
       fn_pct(a.capital_spend_pct),
       fn_dt(a.last_updated_datetime)
FROM wrk_activity w
JOIN stg_activity a ON a.activity_seq = w.activity_seq
LEFT JOIN organisation o ON o.org_key = fn_org_key(a.reporting_org_ref, a.reporting_org_name)
LEFT JOIN ref_collaboration_type rc ON rc.collaboration_type_code = fn_code('', a.collaboration_type_code, 1, 8)
LEFT JOIN ref_flow_type rf ON rf.flow_type_code = fn_code('', a.default_flow_type_code, 0, 65535)
WHERE w.rn = 1
ORDER BY w.activity_seq;

UPDATE wrk_activity w JOIN activity x ON x.source_seq = w.winner_seq SET w.activity_id = x.activity_id;

UPDATE activity a
JOIN (SELECT winner_seq, COUNT(*) AS n FROM wrk_activity GROUP BY winner_seq HAVING COUNT(*) > 1) g ON g.winner_seq = a.source_seq
SET a.dq_note = CONCAT('merged ', g.n, ' source records carrying the same identifier');

INSERT INTO etl_rejected_row (source_table, source_seq, row_key, rule_code, reason)
SELECT 'stg_activity', w.activity_seq, LEFT(w.id_norm, 300), 'R60',
       CONCAT('duplicate identifier; merged into activity_id ', w.activity_id, ' (children kept)')
FROM wrk_activity w WHERE w.rn > 1;

-- =====================================================================
-- STEP 4  CHILD TABLES.  Pattern: normalise -> mark rejects (invalid / duplicate) in wrk_* -> insert survivors -> log rejects
-- =====================================================================

-- ---- 4.1 activity_date  (R11 words->codes, R41 placeholders, R62 duplicates)
INSERT INTO wrk_adate (stg_row_id, activity_seq, activity_id, type_code, raw_date, date_value, is_placeholder, reject_reason)
SELECT x.stg_row_id, x.activity_seq, x.activity_id, x.type_code, x.raw_date, x.date_value, x.is_placeholder,
       CASE WHEN x.type_code IS NULL THEN 'invalid type code'
            WHEN ROW_NUMBER() OVER (PARTITION BY x.activity_id, x.type_code, x.raw_date ORDER BY x.is_winner DESC, x.stg_row_id) > 1 THEN 'duplicate'
       END
FROM (
  SELECT d.stg_row_id, d.activity_seq, m.activity_id, (m.activity_seq = m.winner_seq) AS is_winner,
         fn_code('activity_date_type', d.date_type, 1, 4) AS type_code,
         LEFT(fn_nz(d.iso_date), 40) AS raw_date,
         CASE WHEN fn_date(d.iso_date) IS NULL OR YEAR(fn_date(d.iso_date)) IN (1900, 9999) THEN NULL ELSE fn_date(d.iso_date) END AS date_value,
         CASE WHEN fn_date(d.iso_date) IS NULL OR YEAR(fn_date(d.iso_date)) IN (1900, 9999) THEN 1 ELSE 0 END AS is_placeholder
  FROM stg_activity_date d JOIN wrk_activity m ON m.activity_seq = d.activity_seq) x;

INSERT INTO activity_date (activity_id, date_type_code, date_value, is_placeholder)
SELECT activity_id, type_code, date_value, is_placeholder FROM wrk_adate WHERE reject_reason IS NULL ORDER BY stg_row_id;

INSERT INTO etl_rejected_row (source_table, source_seq, row_key, rule_code, reason)
SELECT 'stg_activity_date', activity_seq, CONCAT('stg_row_id=', stg_row_id), CASE reject_reason WHEN 'duplicate' THEN 'R62' ELSE 'R27' END, reject_reason
FROM wrk_adate WHERE reject_reason IS NOT NULL;

-- ---- 4.2 activity_org  (R12 role words, R24 no identity, R63 duplicates)
INSERT INTO wrk_aorg (stg_row_id, activity_seq, activity_id, org_id, role_code, crs, partner_ref, reject_reason)
SELECT x.stg_row_id, x.activity_seq, x.activity_id, x.org_id, x.role_code, x.crs, x.partner_ref,
       CASE WHEN x.role_code IS NULL THEN 'invalid role'
            WHEN x.org_id IS NULL THEN 'no organisation identity'
            WHEN ROW_NUMBER() OVER (PARTITION BY x.activity_id, x.org_id, x.role_code ORDER BY x.is_winner DESC, x.stg_row_id) > 1 THEN 'duplicate'
       END
FROM (
  SELECT p.stg_row_id, p.activity_seq, m.activity_id, (m.activity_seq = m.winner_seq) AS is_winner, o.org_id,
         fn_code('organisation_role', p.org_role, 1, 4) AS role_code,
         LEFT(fn_nz(p.crs_channel_code), 10) AS crs, LEFT(fn_nz(p.activity_id), 100) AS partner_ref
  FROM stg_participating_org p
  JOIN wrk_activity m ON m.activity_seq = p.activity_seq
  LEFT JOIN organisation o ON o.org_key = fn_org_key(p.org_ref, p.org_name)) x;

INSERT INTO activity_org (activity_id, org_id, role_code, crs_channel_code, partner_activity_ref)
SELECT activity_id, org_id, role_code, crs, partner_ref FROM wrk_aorg WHERE reject_reason IS NULL ORDER BY stg_row_id;

INSERT INTO etl_rejected_row (source_table, source_seq, row_key, rule_code, reason)
SELECT 'stg_participating_org', activity_seq, CONCAT('stg_row_id=', stg_row_id),
       CASE reject_reason WHEN 'duplicate' THEN 'R63' WHEN 'no organisation identity' THEN 'R24' ELSE 'R27' END, reject_reason
FROM wrk_aorg WHERE reject_reason IS NOT NULL;

-- ---- 4.3 sectors  (R01 cdata, R21 default vocabulary, R22 missing code, R34 bad %, R64 duplicates)
INSERT INTO wrk_sector (stg_row_id, activity_seq, activity_id, vocab, code, sector_name, pct, reject_reason)
SELECT x.stg_row_id, x.activity_seq, x.activity_id, x.vocab, x.code, x.sector_name, x.pct,
       CASE WHEN x.code IS NULL THEN 'missing code'
            WHEN ROW_NUMBER() OVER (PARTITION BY x.activity_id, x.vocab, x.code ORDER BY x.is_winner DESC, x.stg_row_id) > 1 THEN 'duplicate'
       END
FROM (
  SELECT s.stg_row_id, s.activity_seq, m.activity_id, (m.activity_seq = m.winner_seq) AS is_winner,
         COALESCE(LEFT(fn_nz(s.vocabulary), 5), '1') AS vocab,
         LEFT(fn_nz(s.sector_code), 100) AS code,
         LEFT(fn_clean_name(s.sector_name), 1100) AS sector_name,
         fn_pct(s.percentage) AS pct
  FROM stg_sector s JOIN wrk_activity m ON m.activity_seq = s.activity_seq) x;

INSERT INTO ref_sector (vocabulary_code, sector_code, sector_name)
SELECT k.vocab, k.code, nm.sector_name
FROM (SELECT DISTINCT vocab, code FROM wrk_sector WHERE code IS NOT NULL) k
LEFT JOIN (
  SELECT vocab, code, sector_name FROM (
    SELECT vocab, code, sector_name,
           ROW_NUMBER() OVER (PARTITION BY vocab, code ORDER BY COUNT(*) DESC, CHAR_LENGTH(sector_name), sector_name) AS rn
    FROM wrk_sector WHERE code IS NOT NULL AND sector_name IS NOT NULL GROUP BY vocab, code, sector_name) z
  WHERE z.rn = 1) nm ON nm.vocab = k.vocab AND nm.code = k.code;

INSERT INTO activity_sector (activity_id, vocabulary_code, sector_code, percentage)
SELECT activity_id, vocab, code, pct FROM wrk_sector WHERE reject_reason IS NULL ORDER BY stg_row_id;

INSERT INTO etl_rejected_row (source_table, source_seq, row_key, rule_code, reason)
SELECT 'stg_sector', activity_seq, CONCAT('stg_row_id=', stg_row_id), CASE reject_reason WHEN 'duplicate' THEN 'R64' ELSE 'R22' END, reject_reason
FROM wrk_sector WHERE reject_reason IS NOT NULL;

-- ---- 4.4 recipient country  (R23 invalid code, R65 duplicates)
INSERT INTO wrk_country (stg_row_id, activity_seq, activity_id, code, pct, reject_reason)
SELECT x.stg_row_id, x.activity_seq, x.activity_id, x.code, x.pct,
       CASE WHEN x.code IS NULL THEN 'invalid code'
            WHEN ROW_NUMBER() OVER (PARTITION BY x.activity_id, x.code ORDER BY x.is_winner DESC, x.stg_row_id) > 1 THEN 'duplicate'
       END
FROM (
  SELECT c.stg_row_id, c.activity_seq, m.activity_id, (m.activity_seq = m.winner_seq) AS is_winner,
         fn_ccode(c.country_code) AS code, fn_pct(c.percentage) AS pct
  FROM stg_recipient_country c JOIN wrk_activity m ON m.activity_seq = c.activity_seq) x;

INSERT INTO activity_country (activity_id, country_code, percentage)
SELECT activity_id, code, pct FROM wrk_country WHERE reject_reason IS NULL ORDER BY stg_row_id;

INSERT INTO etl_rejected_row (source_table, source_seq, row_key, rule_code, reason)
SELECT 'stg_recipient_country', activity_seq, CONCAT('stg_row_id=', stg_row_id), CASE reject_reason WHEN 'duplicate' THEN 'R65' ELSE 'R23' END, reject_reason
FROM wrk_country WHERE reject_reason IS NOT NULL;

-- ---- 4.5 recipient region  (R21 default vocabulary, R22 missing code, R66 duplicates)
INSERT INTO wrk_region (stg_row_id, activity_seq, activity_id, vocab, code, region_name, pct, reject_reason)
SELECT x.stg_row_id, x.activity_seq, x.activity_id, x.vocab, x.code, x.region_name, x.pct,
       CASE WHEN x.code IS NULL THEN 'missing code'
            WHEN ROW_NUMBER() OVER (PARTITION BY x.activity_id, x.vocab, x.code ORDER BY x.is_winner DESC, x.stg_row_id) > 1 THEN 'duplicate'
       END
FROM (
  SELECT r.stg_row_id, r.activity_seq, m.activity_id, (m.activity_seq = m.winner_seq) AS is_winner,
         COALESCE(LEFT(fn_nz(r.vocabulary), 5), '1') AS vocab, LEFT(fn_nz(r.region_code), 40) AS code,
         LEFT(fn_clean_name(r.region_name), 300) AS region_name, fn_pct(r.percentage) AS pct
  FROM stg_recipient_region r JOIN wrk_activity m ON m.activity_seq = r.activity_seq) x;

INSERT INTO ref_region (vocabulary_code, region_code, region_name)
SELECT k.vocab, k.code, nm.region_name
FROM (SELECT DISTINCT vocab, code FROM wrk_region WHERE code IS NOT NULL) k
LEFT JOIN (
  SELECT vocab, code, region_name FROM (
    SELECT vocab, code, region_name,
           ROW_NUMBER() OVER (PARTITION BY vocab, code ORDER BY COUNT(*) DESC, CHAR_LENGTH(region_name), region_name) AS rn
    FROM wrk_region WHERE code IS NOT NULL AND region_name IS NOT NULL GROUP BY vocab, code, region_name) z
  WHERE z.rn = 1) nm ON nm.vocab = k.vocab AND nm.code = k.code;

INSERT INTO activity_region (activity_id, vocabulary_code, region_code, percentage)
SELECT activity_id, vocab, code, pct FROM wrk_region WHERE reject_reason IS NULL ORDER BY stg_row_id;

INSERT INTO etl_rejected_row (source_table, source_seq, row_key, rule_code, reason)
SELECT 'stg_recipient_region', activity_seq, CONCAT('stg_row_id=', stg_row_id), CASE reject_reason WHEN 'duplicate' THEN 'R66' ELSE 'R22' END, reject_reason
FROM wrk_region WHERE reject_reason IS NOT NULL;

-- ---- 4.6 policy markers  (R18 significance, R21 default vocabulary, R67 duplicates)
INSERT INTO wrk_pm (stg_row_id, activity_seq, activity_id, vocab, code, marker_name, signif, reject_reason)
SELECT x.stg_row_id, x.activity_seq, x.activity_id, x.vocab, x.code, x.marker_name, x.signif,
       CASE WHEN x.code IS NULL THEN 'missing code'
            WHEN ROW_NUMBER() OVER (PARTITION BY x.activity_id, x.vocab, x.code ORDER BY x.is_winner DESC, x.stg_row_id) > 1 THEN 'duplicate'
       END
FROM (
  SELECT p.stg_row_id, p.activity_seq, m.activity_id, (m.activity_seq = m.winner_seq) AS is_winner,
         COALESCE(LEFT(fn_nz(p.vocabulary), 5), '1') AS vocab, LEFT(fn_nz(p.marker_code), 120) AS code,
         LEFT(fn_clean_name(p.marker_name), 400) AS marker_name, fn_code('', p.significance, 0, 2) AS signif
  FROM stg_policy_marker p JOIN wrk_activity m ON m.activity_seq = p.activity_seq) x;

INSERT INTO ref_policy_marker (vocabulary_code, marker_code, marker_name)
SELECT k.vocab, k.code, nm.marker_name
FROM (SELECT DISTINCT vocab, code FROM wrk_pm WHERE code IS NOT NULL) k
LEFT JOIN (
  SELECT vocab, code, marker_name FROM (
    SELECT vocab, code, marker_name,
           ROW_NUMBER() OVER (PARTITION BY vocab, code ORDER BY COUNT(*) DESC, CHAR_LENGTH(marker_name), marker_name) AS rn
    FROM wrk_pm WHERE code IS NOT NULL AND marker_name IS NOT NULL GROUP BY vocab, code, marker_name) z
  WHERE z.rn = 1) nm ON nm.vocab = k.vocab AND nm.code = k.code;

INSERT INTO activity_policy_marker (activity_id, vocabulary_code, marker_code, significance)
SELECT activity_id, vocab, code, signif FROM wrk_pm WHERE reject_reason IS NULL ORDER BY stg_row_id;

INSERT INTO etl_rejected_row (source_table, source_seq, row_key, rule_code, reason)
SELECT 'stg_policy_marker', activity_seq, CONCAT('stg_row_id=', stg_row_id), CASE reject_reason WHEN 'duplicate' THEN 'R67' ELSE 'R22' END, reject_reason
FROM wrk_pm WHERE reject_reason IS NOT NULL;

-- ---- 4.7 related activities  (R68 duplicates, R85 resolved links)
INSERT INTO wrk_rel (stg_row_id, activity_seq, activity_id, related_identifier, rtype, reject_reason)
SELECT x.stg_row_id, x.activity_seq, x.activity_id, x.related, x.rtype,
       CASE WHEN x.related IS NULL OR x.rtype IS NULL THEN 'invalid link'
            WHEN ROW_NUMBER() OVER (PARTITION BY x.activity_id, (x.related COLLATE utf8mb4_bin), x.rtype ORDER BY x.is_winner DESC, x.stg_row_id) > 1 THEN 'duplicate'
       END
FROM (
  SELECT r.stg_row_id, r.activity_seq, m.activity_id, (m.activity_seq = m.winner_seq) AS is_winner,
         LEFT(fn_nz(r.related_ref), 150) AS related, fn_code('', r.related_type, 1, 5) AS rtype
  FROM stg_related_activity r JOIN wrk_activity m ON m.activity_seq = r.activity_seq) x;

UPDATE wrk_rel w JOIN activity a ON a.iati_identifier = w.related_identifier SET w.related_activity_id = a.activity_id;

INSERT INTO activity_relation (activity_id, related_identifier, relation_type_code, related_activity_id)
SELECT activity_id, related_identifier, rtype, related_activity_id FROM wrk_rel WHERE reject_reason IS NULL ORDER BY stg_row_id;

INSERT INTO etl_rejected_row (source_table, source_seq, row_key, rule_code, reason)
SELECT 'stg_related_activity', activity_seq, CONCAT('stg_row_id=', stg_row_id), CASE reject_reason WHEN 'duplicate' THEN 'R68' ELSE 'R27' END, reject_reason
FROM wrk_rel WHERE reject_reason IS NOT NULL;

-- ---- 4.8 budgets  (R30 inherited currency, R31 rounding, R42 suspect dates, R69 duplicates)
INSERT INTO wrk_budget (stg_row_id, activity_seq, activity_id, btype, bstatus, pstart, pend, amount_raw, amount,
                        currency, inherited, value_date, suspect, reject_reason)
SELECT x.stg_row_id, x.activity_seq, x.activity_id, x.btype, x.bstatus, x.pstart, x.pend, x.amount_raw, ROUND(x.amount_raw, 2),
       x.currency, x.inherited, x.value_date,
       CASE WHEN x.pend < x.pstart OR YEAR(x.pstart) IN (1900, 9999) OR YEAR(x.pend) IN (1900, 9999) THEN 1 ELSE 0 END,
       CASE WHEN x.pstart IS NULL OR x.pend IS NULL THEN 'invalid period'
            WHEN x.amount_raw IS NULL THEN 'invalid amount'
            WHEN ROW_NUMBER() OVER (PARTITION BY x.activity_id, x.btype, x.bstatus, x.pstart, x.pend, ROUND(x.amount_raw, 2), x.currency, x.value_date
                                    ORDER BY x.is_winner DESC, x.stg_row_id) > 1 THEN 'duplicate'
       END
FROM (
  SELECT b.stg_row_id, b.activity_seq, m.activity_id, (m.activity_seq = m.winner_seq) AS is_winner,
         fn_code('', b.budget_type, 1, 2) AS btype, fn_code('', b.budget_status, 1, 2) AS bstatus,
         fn_date(b.period_start) AS pstart, fn_date(b.period_end) AS pend, fn_num(b.value_amount) AS amount_raw,
         COALESCE(fn_cur(b.value_currency), fn_cur(a.default_currency)) AS currency,
         CASE WHEN fn_cur(b.value_currency) IS NULL THEN 1 ELSE 0 END AS inherited,
         fn_date(b.value_date) AS value_date
  FROM stg_budget b
  JOIN wrk_activity m ON m.activity_seq = b.activity_seq
  JOIN stg_activity a ON a.activity_seq = b.activity_seq) x;

INSERT INTO activity_budget (activity_id, budget_type, budget_status, period_start, period_end, amount,
                             currency_code, currency_inherited, value_date, is_date_suspect)
SELECT activity_id, btype, bstatus, pstart, pend, amount, currency, inherited, value_date, suspect
FROM wrk_budget WHERE reject_reason IS NULL ORDER BY stg_row_id;

INSERT INTO etl_rejected_row (source_table, source_seq, row_key, rule_code, reason)
SELECT 'stg_budget', activity_seq, CONCAT('stg_row_id=', stg_row_id), CASE reject_reason WHEN 'duplicate' THEN 'R69' ELSE 'R27' END, reject_reason
FROM wrk_budget WHERE reject_reason IS NOT NULL;

-- ---- 4.9 locations: every row is kept  (R20 class 0, R50 invalid coordinates -> NULL + flag, R51 SRS spelling)
INSERT INTO activity_location (activity_id, location_ref, location_name, location_description, reach_code,
                               gazetteer_vocab, gazetteer_code, admin_vocab, admin_level, admin_code,
                               exactness_code, location_class_code, feature_designation, latitude, longitude, is_coord_suspect)
SELECT m.activity_id, LEFT(fn_nz(l.location_ref), 100), fn_clean_text(l.location_name), fn_clean_text(l.location_description),
       fn_code('', l.location_reach_code, 1, 2), LEFT(fn_nz(l.location_id_vocab), 5), LEFT(fn_nz(l.location_id_code), 100),
       LEFT(fn_nz(l.admin_vocab), 5), fn_code('', l.admin_level, 0, 5), LEFT(fn_nz(l.admin_code), 100),
       fn_code('', l.exactness_code, 1, 2), fn_code('', l.location_class_code, 1, 4), LEFT(fn_nz(l.feature_designation_code), 40),
       c.lat, c.lon, c.suspect
FROM stg_location l
JOIN wrk_activity m ON m.activity_seq = l.activity_seq
JOIN (
  SELECT p.stg_row_id,
         CASE WHEN p.ok AND ABS(p.la) <= 90 AND ABS(p.lo) <= 180 THEN p.la END AS lat,
         CASE WHEN p.ok AND ABS(p.la) <= 90 AND ABS(p.lo) <= 180 THEN p.lo END AS lon,
         CASE WHEN p.pos IS NOT NULL AND NOT (p.ok AND ABS(p.la) <= 90 AND ABS(p.lo) <= 180) THEN 1 ELSE 0 END AS suspect
  FROM (
    SELECT q.stg_row_id, q.pos,
           (q.pos REGEXP '^-?([0-9]+(\\.[0-9]*)?|\\.[0-9]+) -?([0-9]+(\\.[0-9]*)?|\\.[0-9]+)$') AS ok,
           CASE WHEN q.pos REGEXP '^-?([0-9]+(\\.[0-9]*)?|\\.[0-9]+) -?([0-9]+(\\.[0-9]*)?|\\.[0-9]+)$'
                THEN CAST(SUBSTRING_INDEX(q.pos, ' ', 1) AS DECIMAL(30,10)) END AS la,
           CASE WHEN q.pos REGEXP '^-?([0-9]+(\\.[0-9]*)?|\\.[0-9]+) -?([0-9]+(\\.[0-9]*)?|\\.[0-9]+)$'
                THEN CAST(SUBSTRING_INDEX(q.pos, ' ', -1) AS DECIMAL(30,10)) END AS lo
    FROM (SELECT stg_row_id, REGEXP_REPLACE(fn_nz(point_pos), '[[:space:]]+', ' ', 1, 0, 'c') AS pos FROM stg_location) q) p) c
  ON c.stg_row_id = l.stg_row_id
ORDER BY l.stg_row_id;

-- ---- 4.10 transactions  (R10 legacy types, R15 booleans, R17 tied, R25 country, R30 currency, R31 rounding, R40 dates, R61 duplicates)
INSERT INTO wrk_tx (stg_row_id, activity_seq, activity_id, is_winner, tx_ref, type_code, tx_date, amount_raw, amount,
                    currency, inherited, value_date, provider_org_id, receiver_org_id, provider_activity_ref,
                    receiver_activity_ref, descr, aid, finance, flow, tied, channel, sector, country, humanitarian,
                    date_suspect, dedup_hash, reject_reason)
SELECT y.stg_row_id, y.activity_seq, y.activity_id, y.is_winner, y.tx_ref, y.type_code, y.tx_date, y.amount_raw, ROUND(y.amount_raw, 2),
       y.currency, y.inherited, y.value_date, y.provider_org_id, y.receiver_org_id, y.pact, y.ract, y.descr,
       y.aid, y.finance, y.flow, y.tied, y.channel, y.sector, y.country, y.humanitarian,
       CASE WHEN y.tx_date < '1990-01-01' OR y.tx_date > CAST(@file_date AS DATE) THEN 1 ELSE 0 END,
       MD5(CONCAT(y.activity_id, '|', COALESCE(y.type_code,''), '|', COALESCE(y.tx_date,''), '|', COALESCE(ROUND(y.amount_raw,2),''), '|',
                  COALESCE(y.currency,''), '|', COALESCE(y.provider_org_id,''), '|', COALESCE(y.receiver_org_id,''), '|',
                  COALESCE(y.pact,''), '|', COALESCE(y.ract,''), '|', MD5(COALESCE(y.descr,'')), '|', COALESCE(y.tx_ref,''), '|',
                  COALESCE(y.aid,''), '|', COALESCE(y.finance,''), '|', COALESCE(y.flow,''), '|', COALESCE(y.tied,''), '|',
                  COALESCE(y.channel,''), '|', COALESCE(y.sector,''), '|', COALESCE(y.country,''), '|',
                  COALESCE(y.humanitarian,''), '|', COALESCE(y.value_date,''))),
       CASE WHEN y.type_code IS NULL THEN 'invalid type'
            WHEN y.tx_date IS NULL THEN 'invalid date'
            WHEN y.amount_raw IS NULL THEN 'invalid amount'
            WHEN y.currency IS NULL THEN 'no currency'
       END
FROM (
  SELECT t.stg_row_id, t.activity_seq, m.activity_id, (m.activity_seq = m.winner_seq) AS is_winner,
         LEFT(fn_nz(t.tx_ref), 255) AS tx_ref,
         fn_code('transaction_type', t.tx_type_code, 1, 13) AS type_code,
         fn_date(t.tx_date) AS tx_date,
         fn_num(t.value_amount) AS amount_raw,
         COALESCE(fn_cur(t.value_currency), fn_cur(a.default_currency)) AS currency,
         CASE WHEN fn_cur(t.value_currency) IS NULL THEN 1 ELSE 0 END AS inherited,
         fn_date(t.value_date) AS value_date,
         op.org_id AS provider_org_id, orc.org_id AS receiver_org_id,
         LEFT(fn_nz(t.provider_activity_id), 100) AS pact, LEFT(fn_nz(t.receiver_activity_id), 160) AS ract,
         fn_clean_text(t.tx_description) AS descr,
         fn_aid(t.aid_type_code) AS aid,
         fn_code('', t.finance_type_code, 0, 65535) AS finance,
         fn_code('', t.flow_type_code, 0, 65535) AS flow,
         fn_code('tied_status', t.tied_status_code, 3, 5) AS tied,
         fn_code('', t.disbursement_channel_code, 1, 4) AS channel,
         LEFT(fn_nz(t.sector_code), 100) AS sector,
         fn_ccode(t.recipient_country_code) AS country,
         fn_bool(t.humanitarian) AS humanitarian
  FROM stg_transaction t
  JOIN wrk_activity m ON m.activity_seq = t.activity_seq
  JOIN stg_activity a ON a.activity_seq = t.activity_seq
  LEFT JOIN organisation op  ON op.org_key  = fn_org_key(t.provider_ref, t.provider_name)
  LEFT JOIN organisation orc ON orc.org_key = fn_org_key(t.receiver_ref, t.receiver_name)) y;

-- exact duplicates: identical in EVERY stored business column (after cleaning); the copy from the surviving activity record wins
INSERT INTO wrk_tx_rank (stg_row_id, rn)
SELECT stg_row_id, ROW_NUMBER() OVER (PARTITION BY dedup_hash ORDER BY is_winner DESC, stg_row_id)
FROM wrk_tx WHERE reject_reason IS NULL;

UPDATE wrk_tx t JOIN wrk_tx_rank r ON r.stg_row_id = t.stg_row_id SET t.reject_reason = 'duplicate' WHERE r.rn > 1;

INSERT INTO aid_transaction (activity_id, tx_ref, tx_type_code, tx_date, amount, currency_code, currency_inherited, value_date,
                             provider_org_id, receiver_org_id, provider_activity_ref, receiver_activity_ref, description,
                             aid_type_code, finance_type_code, flow_type_code, tied_status_code, disbursement_channel_code,
                             sector_code, recipient_country_code, is_humanitarian, is_date_suspect)
SELECT activity_id, tx_ref, type_code, tx_date, amount, currency, inherited, value_date, provider_org_id, receiver_org_id,
       provider_activity_ref, receiver_activity_ref, descr, aid, finance, flow, tied, channel, sector, country, humanitarian, date_suspect
FROM wrk_tx WHERE reject_reason IS NULL ORDER BY stg_row_id;

INSERT INTO etl_rejected_row (source_table, source_seq, row_key, rule_code, reason)
SELECT 'stg_transaction', activity_seq, CONCAT('stg_row_id=', stg_row_id), CASE reject_reason WHEN 'duplicate' THEN 'R61' ELSE 'R27' END, reject_reason
FROM wrk_tx WHERE reject_reason IS NOT NULL;

-- =====================================================================
-- STEP 5  DERIVED VALUES
-- =====================================================================
-- 5.1 outliers (R33): |amount| extreme for ITS OWN currency  ->  flag only, never delete
UPDATE aid_transaction t
JOIN (SELECT currency_code, AVG(LOG10(ABS(amount))) AS mu, STDDEV_SAMP(LOG10(ABS(amount))) AS sd
      FROM aid_transaction WHERE amount <> 0 GROUP BY currency_code HAVING COUNT(*) >= 50) s
  ON s.currency_code = t.currency_code
SET t.is_amount_outlier = 1
WHERE t.amount <> 0 AND LOG10(ABS(t.amount)) > s.mu + @outlier_z * s.sd;

-- 5.2 Pakistan scope (R80-R84): first rule that matches wins; is_pakistan_scope is generated from scope_basis
UPDATE activity a
SET a.scope_basis = CASE
  WHEN EXISTS (SELECT 1 FROM activity_country  c WHERE c.activity_id = a.activity_id AND c.country_code = 'PK') THEN 'country'
  WHEN EXISTS (SELECT 1 FROM aid_transaction   t WHERE t.activity_id = a.activity_id AND t.recipient_country_code = 'PK') THEN 'tx_country'
  WHEN EXISTS (SELECT 1 FROM activity_location l WHERE l.activity_id = a.activity_id AND l.in_pk_bbox = 1) THEN 'location'
  WHEN a.title LIKE '%pakistan%' THEN 'title'
  ELSE 'none' END;

-- 5.3 initial load of the deliberate denormalisation (USD only; triggers keep it current in Task 6)
INSERT INTO activity_financial_summary (activity_id, n_transactions, n_usd_transactions, usd_incoming_funds, usd_commitment,
                                        usd_disbursement, usd_expenditure, first_tx_date, last_tx_date)
SELECT a.activity_id, COUNT(t.tx_id), COALESCE(SUM(t.currency_code = 'USD'), 0),
       COALESCE(SUM(CASE WHEN t.currency_code = 'USD' AND t.tx_type_code = 1 THEN t.amount END), 0),
       COALESCE(SUM(CASE WHEN t.currency_code = 'USD' AND t.tx_type_code = 2 THEN t.amount END), 0),
       COALESCE(SUM(CASE WHEN t.currency_code = 'USD' AND t.tx_type_code = 3 THEN t.amount END), 0),
       COALESCE(SUM(CASE WHEN t.currency_code = 'USD' AND t.tx_type_code = 4 THEN t.amount END), 0),
       MIN(t.tx_date), MAX(t.tx_date)
FROM activity a LEFT JOIN aid_transaction t ON t.activity_id = a.activity_id
GROUP BY a.activity_id;

-- =====================================================================
-- STEP 6  ROW-COUNT RECONCILIATION  raw -> staging -> final   (unexplained_rows MUST be 0 on every line)
--   raw_rows = rows written by 00_xml_to_csv.py (shred_manifest.csv); staging_rows = what LOAD DATA put in stg_*
-- =====================================================================
INSERT INTO etl_row_reconciliation (source_table, final_table, raw_rows, staging_rows, final_rows, rejected_rows, merged_rows)
SELECT 'stg_activity', 'activity', 11163, (SELECT COUNT(*) FROM stg_activity), (SELECT COUNT(*) FROM activity),
       (SELECT COUNT(*) FROM etl_rejected_row WHERE source_table = 'stg_activity'), 0
UNION ALL SELECT 'stg_activity_date', 'activity_date', 36843, (SELECT COUNT(*) FROM stg_activity_date), (SELECT COUNT(*) FROM activity_date),
       (SELECT COUNT(*) FROM etl_rejected_row WHERE source_table = 'stg_activity_date'), 0
UNION ALL SELECT 'stg_participating_org', 'activity_org', 43466, (SELECT COUNT(*) FROM stg_participating_org), (SELECT COUNT(*) FROM activity_org),
       (SELECT COUNT(*) FROM etl_rejected_row WHERE source_table = 'stg_participating_org'), 0
UNION ALL SELECT 'stg_sector', 'activity_sector', 23411, (SELECT COUNT(*) FROM stg_sector), (SELECT COUNT(*) FROM activity_sector),
       (SELECT COUNT(*) FROM etl_rejected_row WHERE source_table = 'stg_sector'), 0
UNION ALL SELECT 'stg_recipient_country', 'activity_country', 30938, (SELECT COUNT(*) FROM stg_recipient_country), (SELECT COUNT(*) FROM activity_country),
       (SELECT COUNT(*) FROM etl_rejected_row WHERE source_table = 'stg_recipient_country'), 0
UNION ALL SELECT 'stg_recipient_region', 'activity_region', 2810, (SELECT COUNT(*) FROM stg_recipient_region), (SELECT COUNT(*) FROM activity_region),
       (SELECT COUNT(*) FROM etl_rejected_row WHERE source_table = 'stg_recipient_region'), 0
UNION ALL SELECT 'stg_policy_marker', 'activity_policy_marker', 22546, (SELECT COUNT(*) FROM stg_policy_marker), (SELECT COUNT(*) FROM activity_policy_marker),
       (SELECT COUNT(*) FROM etl_rejected_row WHERE source_table = 'stg_policy_marker'), 0
UNION ALL SELECT 'stg_related_activity', 'activity_relation', 50374, (SELECT COUNT(*) FROM stg_related_activity), (SELECT COUNT(*) FROM activity_relation),
       (SELECT COUNT(*) FROM etl_rejected_row WHERE source_table = 'stg_related_activity'), 0
UNION ALL SELECT 'stg_budget', 'activity_budget', 55861, (SELECT COUNT(*) FROM stg_budget), (SELECT COUNT(*) FROM activity_budget),
       (SELECT COUNT(*) FROM etl_rejected_row WHERE source_table = 'stg_budget'), 0
UNION ALL SELECT 'stg_location', 'activity_location', 34017, (SELECT COUNT(*) FROM stg_location), (SELECT COUNT(*) FROM activity_location),
       (SELECT COUNT(*) FROM etl_rejected_row WHERE source_table = 'stg_location'), 0
UNION ALL SELECT 'stg_transaction', 'aid_transaction', 330095, (SELECT COUNT(*) FROM stg_transaction), (SELECT COUNT(*) FROM aid_transaction),
       (SELECT COUNT(*) FROM etl_rejected_row WHERE source_table = 'stg_transaction'), 0;

-- =====================================================================
-- STEP 7  TRANSFORMATION LOG  (generated block: one row per rule; counts are measured on the data, not typed in)
-- =====================================================================
INSERT INTO etl_transformation_log (rule_code, problem, rule_applied, rows_affected, reason) VALUES
  ('R01', 'Sector names wrapped in +![cdata[ ... ]]+', 'Strip the wrapper (fn_clean_text) before the name is stored in ref_sector',
   (SELECT COUNT(*) FROM stg_sector WHERE sector_name LIKE '%+![cdata[%'),
   'Export artefact, not part of the name; leaves 1 clean name per sector code'),
  ('R02', 'Word ''comma'' replacing '','' in titles, descriptions, organisation/sector/region names and transaction text', 'Replace '' ?comma'' with '','' unless followed by ''nd'' or ''s'' at a word end (keeps command/commander/commas); applied in fn_clean_text, so organisation keys are built from repaired names',
   (SELECT COUNT(*) FROM stg_activity WHERE title REGEXP ' ?comma(?!nd|s\\b)') + (SELECT COUNT(*) FROM stg_activity WHERE description_first REGEXP ' ?comma(?!nd|s\\b)') + (SELECT COUNT(*) FROM stg_participating_org WHERE org_name REGEXP ' ?comma(?!nd|s\\b)') + (SELECT COUNT(*) FROM stg_transaction WHERE provider_name REGEXP ' ?comma(?!nd|s\\b)') + (SELECT COUNT(*) FROM stg_transaction WHERE receiver_name REGEXP ' ?comma(?!nd|s\\b)') + (SELECT COUNT(*) FROM stg_transaction WHERE tx_description REGEXP ' ?comma(?!nd|s\\b)') + (SELECT COUNT(*) FROM stg_sector WHERE sector_name REGEXP ' ?comma(?!nd|s\\b)') + (SELECT COUNT(*) FROM stg_recipient_region WHERE region_name REGEXP ' ?comma(?!nd|s\\b)'),
   'Export artefact; unrepaired it splits one organisation into many spellings and breaks text search. Risk: a genuine standalone ''comma'' would also change'),
  ('R03', 'Masked organisation names (''*****'')', 'Treated as missing (NULL); organisation identity falls back to the IATI ref, or the row is rejected (R24) when no ref exists',
   (SELECT COUNT(*) FROM stg_participating_org WHERE fn_trim(org_name) REGEXP '^[*]+$') + (SELECT COUNT(*) FROM stg_transaction WHERE fn_trim(receiver_name) REGEXP '^[*]+$'),
   'A mask carries no information and must never become an organisation called ''*****'''),
  ('R04', 'Titles with leading/trailing whitespace (spaces, tabs, newlines)', 'fn_trim removes ALL surrounding whitespace; inner runs collapse to one space for names',
   (SELECT COUNT(*) FROM stg_activity WHERE title <> (fn_trim(title) COLLATE utf8mb4_bin)),
   'TRIM() alone only removes spaces; whitespace variants would create false duplicates'),
  ('R05', 'Blank activity title', 'Replaced by ''(untitled)''; the CHECK ck_activity_title forbids empty titles',
   (SELECT COUNT(*) FROM stg_activity WHERE fn_nz(title) IS NULL),
   'NOT NULL title keeps lists readable; the raw blank stays in stg_activity'),
  ('R06', 'Replacement character U+FFFD (encoding damage) in text', 'Kept as-is and reported; cannot be repaired reliably',
   (SELECT COUNT(*) FROM stg_activity WHERE LOCATE(CONVERT(0xEFBFBD USING utf8mb4) COLLATE utf8mb4_bin, title) > 0) + (SELECT COUNT(*) FROM stg_transaction WHERE LOCATE(CONVERT(0xEFBFBD USING utf8mb4) COLLATE utf8mb4_bin, receiver_name) > 0) + (SELECT COUNT(*) FROM stg_transaction WHERE LOCATE(CONVERT(0xEFBFBD USING utf8mb4) COLLATE utf8mb4_bin, tx_description) > 0),
   'Guessing the lost character would invent data (fidelity over cleanliness)'),
  ('R10', 'Legacy IATI 1.x transaction-type letters (D, C)', 'Mapped through ref_code_alias: D->3 Disbursement, C->2 Outgoing commitment (assumption for C)',
   (SELECT COUNT(*) FROM stg_transaction WHERE tx_type_code NOT REGEXP '^[0-9]+$'),
   'Mixed numeric/letter codes break grouping by type'),
  ('R11', 'Activity-date types written as words (start-actual, end-actual)', 'Mapped to 1-4 through ref_code_alias',
   (SELECT COUNT(*) FROM stg_activity_date WHERE date_type NOT REGEXP '^[0-9]+$'),
   'Same meaning as codes 2 and 4'),
  ('R12', 'Organisation roles written as words (Funding, Implementing)', 'Mapped to 1-4 through ref_code_alias',
   (SELECT COUNT(*) FROM stg_participating_org WHERE org_role NOT REGEXP '^[0-9]+$'),
   'Same meaning as codes 1 and 4'),
  ('R13', 'Hierarchy coded ''01'' / ''02''', 'Leading zero removed (alias) -> 1 / 2',
   (SELECT COUNT(*) FROM stg_activity WHERE hierarchy IN ('01','02')),
   'Same meaning as 1 / 2'),
  ('R14', 'Hierarchy ''0'' (not a valid level)', 'Set to NULL',
   (SELECT COUNT(*) FROM stg_activity WHERE hierarchy = '0'),
   'Valid levels are 1-5; CHECK ck_activity_hierarchy'),
  ('R15', 'Humanitarian flag spelled true/false', 'Mapped to 1/0 (fn_bool); activities and transactions',
   (SELECT COUNT(*) FROM stg_activity WHERE humanitarian IN ('true','false')) + (SELECT COUNT(*) FROM stg_transaction WHERE humanitarian IN ('true','false')),
   'One boolean spelling'),
  ('R16', 'Default currency ''gbp'' (lower case) and ''USS'' (typo)', 'Upper-cased; USS mapped to USD through ref_code_alias (assumption, flagged)',
   (SELECT COUNT(*) FROM stg_activity WHERE (fn_trim(default_currency) COLLATE utf8mb4_bin) <> (UPPER(fn_trim(default_currency)) COLLATE utf8mb4_bin) OR (fn_trim(default_currency) COLLATE utf8mb4_bin) = 'USS'),
   'FK to ref_currency needs one spelling per code'),
  ('R17', 'Tied-status field holds an aid-type code (C01)', 'Out-of-domain value set to NULL; domain 3/4/5 enforced by CHECK',
   (SELECT COUNT(*) FROM stg_activity WHERE fn_trim(default_tied_status_code) NOT IN ('','3','4','5')) + (SELECT COUNT(*) FROM stg_transaction WHERE fn_trim(tied_status_code) NOT IN ('','3','4','5')),
   'A wrong-field value is not a tied status'),
  ('R18', 'Policy significance 3 or 4 (valid values 0-2)', 'Set to NULL',
   (SELECT COUNT(*) FROM stg_policy_marker WHERE fn_trim(significance) NOT IN ('','0','1','2')),
   'Out of codelist; CHECK ck_apm_signif'),
  ('R19', 'Activity scope code 0 (valid 1-8)', 'Set to NULL',
   (SELECT COUNT(*) FROM stg_activity WHERE activity_scope_code = '0'),
   'Out of codelist; CHECK ck_activity_scope'),
  ('R20', 'Location class code 0 (valid 1-4)', 'Set to NULL',
   (SELECT COUNT(*) FROM stg_location WHERE location_class_code = '0'),
   'Out of codelist; CHECK ck_loc_class'),
  ('R21', 'Blank vocabulary on sectors, regions, policy markers', 'Defaulted to ''1'' (the IATI default vocabulary)',
   (SELECT COUNT(*) FROM stg_sector WHERE fn_nz(vocabulary) IS NULL) + (SELECT COUNT(*) FROM stg_recipient_region WHERE fn_nz(vocabulary) IS NULL) + (SELECT COUNT(*) FROM stg_policy_marker WHERE fn_nz(vocabulary) IS NULL),
   'IATI rule: no vocabulary attribute means vocabulary 1'),
  ('R22', 'Sector / region / marker rows without a code', 'Rejected to etl_rejected_row',
   (SELECT COUNT(*) FROM etl_rejected_row WHERE rule_code = 'R22'),
   'A coded row without a code cannot be keyed or interpreted'),
  ('R23', 'Recipient-country rows with invalid code (''GLOBAL'', blank)', 'Rejected to etl_rejected_row (must be 2 letters)',
   (SELECT COUNT(*) FROM etl_rejected_row WHERE rule_code = 'R23'),
   'FK to ref_country (ISO 3166 alpha-2)'),
  ('R24', 'Participating-org rows with no identifiable organisation (no ref, no usable name)', 'Rejected to etl_rejected_row',
   (SELECT COUNT(*) FROM etl_rejected_row WHERE rule_code = 'R24'),
   'A participation link needs an organisation'),
  ('R25', 'Transaction recipient-country not a 2-letter code', 'Set to NULL (transaction kept)',
   (SELECT COUNT(*) FROM stg_transaction WHERE fn_nz(recipient_country_code) IS NOT NULL AND fn_ccode(recipient_country_code) IS NULL),
   'The money movement is valid even if its country tag is not'),
  ('R26', 'Aid / finance / flow codes seen in the data but absent from the standard seed list', 'Added to the ref_* table with is_standard = 0 (flows labelled UNVERIFIED)',
   (SELECT COUNT(*) FROM ref_aid_type WHERE is_standard = 0) + (SELECT COUNT(*) FROM ref_finance_type WHERE is_standard = 0) + (SELECT COUNT(*) FROM ref_flow_type WHERE label LIKE 'UNVERIFIED%'),
   'Keep the data; make the non-standard code visible instead of dropping rows'),
  ('R27', 'Any other row rejected (invalid type/date/amount/currency)', 'Rejected to etl_rejected_row',
   (SELECT COUNT(*) FROM etl_rejected_row WHERE rule_code = 'R27'),
   'Safety net: expected to be 0 on this file'),
  ('R30', 'Blank currency on transactions and budgets', 'Inherited from the activity default currency; currency_inherited = 1',
   (SELECT COUNT(*) FROM stg_transaction WHERE fn_cur(value_currency) IS NULL) + (SELECT COUNT(*) FROM stg_budget WHERE fn_cur(value_currency) IS NULL),
   'IATI rule: value currency defaults to the activity''s; resolvable for every row (0 left unresolved)'),
  ('R31', 'Amounts with sub-cent precision (up to 16 decimals)', 'Rounded half-up to 2 decimals (DECIMAL(20,2))',
   (SELECT COUNT(*) FROM stg_transaction WHERE fn_num(value_amount) IS NOT NULL AND ABS(fn_num(value_amount) - ROUND(fn_num(value_amount),2)) > 0.000000001) + (SELECT COUNT(*) FROM stg_budget WHERE fn_num(value_amount) IS NOT NULL AND ABS(fn_num(value_amount) - ROUND(fn_num(value_amount),2)) > 0.000000001),
   'Money is stored in cents; maximum error 0.005 per row (immaterial)'),
  ('R32', 'Negative amounts (transactions and budgets)', 'Kept unchanged',
   (SELECT COUNT(*) FROM stg_transaction WHERE fn_num(value_amount) < 0) + (SELECT COUNT(*) FROM stg_budget WHERE fn_num(value_amount) < 0),
   'Reversals and corrections are real events; deleting them would overstate totals'),
  ('R33', 'Extreme amounts (e.g. KRW/NZD scale) distort aggregates', 'Flag is_amount_outlier = 1 when log10(|amount|) exceeds the currency mean by more than 3 standard deviations (currencies with >= 50 rows); row kept',
   (SELECT COUNT(*) FROM aid_transaction WHERE is_amount_outlier = 1),
   'Statistical outliers are flagged, not removed; analysts decide per question (tolerance +/-3 rows vs reference)'),
  ('R34', 'Percentages outside 0-100 (sector -4.5, 104.5; region up to 194.89)', 'Set to NULL; CHECK 0-100 on all percentage columns',
   (SELECT COUNT(*) FROM stg_sector WHERE fn_num(percentage) < 0 OR fn_num(percentage) > 100) + (SELECT COUNT(*) FROM stg_recipient_region WHERE fn_num(percentage) < 0 OR fn_num(percentage) > 100) + (SELECT COUNT(*) FROM stg_recipient_country WHERE fn_num(percentage) < 0 OR fn_num(percentage) > 100),
   'A share above 100 % or below 0 % is impossible'),
  ('R40', 'Transaction dates before 1990 or after the file date (2026-12-04)', 'Kept; is_date_suspect = 1 (final rows)',
   (SELECT COUNT(*) FROM aid_transaction WHERE is_date_suspect = 1),
   'Likely typos (e.g. 1919) but not provably wrong; excluded from time charts instead of deleted'),
  ('R41', 'Placeholder activity dates (1900-01-01, 9999-12-31)', 'date_value set to NULL, is_placeholder = 1',
   (SELECT COUNT(*) FROM activity_date WHERE is_placeholder = 1),
   'Placeholders are not real dates'),
  ('R42', 'Budgets with end before start, or placeholder period dates', 'Kept; is_date_suspect = 1 (CHECK allows end < start only when flagged)',
   (SELECT COUNT(*) FROM activity_budget WHERE is_date_suspect = 1),
   'Fidelity: the amount may still be right'),
  ('R43', 'last-updated timestamps with fraction or +00:00 offset', 'First 19 characters used; offset ignored',
   (SELECT COUNT(*) FROM stg_activity WHERE CHAR_LENGTH(fn_trim(last_updated_datetime)) > 19),
   'All stamps become one DATETIME format (time-zone shift of hours is irrelevant for freshness by year)'),
  ('R44', 'Missing last-updated (all FCDO activities)', 'Stored as NULL; such a record loses the ''latest wins'' tie-break',
   (SELECT COUNT(*) FROM stg_activity WHERE fn_nz(last_updated_datetime) IS NULL),
   'Cannot invent a date'),
  ('R50', 'Coordinates unparsable or out of range (e.g. latitude 106.9)', 'latitude and longitude set to NULL, is_coord_suspect = 1; CHECKs on range and on lat/lon pairing',
   (SELECT COUNT(*) FROM activity_location WHERE is_coord_suspect = 1),
   'A wrong point is worse than no point; the raw text stays in stg_location'),
  ('R51', 'Coordinate reference system spelled 4 ways (+1 truncated)', 'Not stored: all values denote WGS-84 / EPSG:4326',
   (SELECT COUNT(*) FROM stg_location WHERE fn_nz(point_srs) IS NOT NULL AND (fn_trim(point_srs) COLLATE utf8mb4_bin) <> 'http://www.opengis.net/def/crs/EPSG/0/4326'),
   'One implicit CRS; documented'),
  ('R52', 'Valid coordinates outside the Pakistan bounding box (regional/global activities)', 'Kept; in_pk_bbox = 0 (generated column)',
   (SELECT COUNT(*) FROM activity_location WHERE in_pk_bbox = 0),
   'Out-of-country points are real, not errors'),
  ('R60', 'Repeated iati-identifier (67 identifiers, 196 records)', 'Latest last_updated wins (ties: more transactions, then higher sequence); losers'' children re-pointed to the survivor; loser rows logged in etl_rejected_row',
   (SELECT COUNT(*) FROM etl_rejected_row WHERE rule_code = 'R60'),
   'Same project published twice; copies differ (status differs in 13 groups) so the newest is authoritative, but no child data is lost'),
  ('R61', 'Duplicate transactions (identical in every stored column after cleaning)', 'Keep one (survivor''s copy first); rest to etl_rejected_row',
   (SELECT COUNT(*) FROM etl_rejected_row WHERE rule_code = 'R61'),
   'Stricter than a 7-column match: rows differing in aid type, sector, ref etc. are NOT duplicates'),
  ('R62', 'Duplicate activity dates', 'Keep one per (activity, type, date)',
   (SELECT COUNT(*) FROM etl_rejected_row WHERE rule_code = 'R62'),
   'Exact repeats (also created by merging copies)'),
  ('R63', 'Duplicate organisation roles per activity', 'Keep one per (activity, organisation, role)',
   (SELECT COUNT(*) FROM etl_rejected_row WHERE rule_code = 'R63'),
   'Composite primary key'),
  ('R64', 'Duplicate sector rows per activity', 'Keep one per (activity, vocabulary, code): survivor''s copy first, then first in file; percentages are NOT summed',
   (SELECT COUNT(*) FROM etl_rejected_row WHERE rule_code = 'R64'),
   'Summing would invent a number; 63 groups differ in % and are listed in etl_rejected_row'),
  ('R65', 'Duplicate recipient-country rows', 'Keep one per (activity, country)',
   (SELECT COUNT(*) FROM etl_rejected_row WHERE rule_code = 'R65'),
   'Composite primary key'),
  ('R66', 'Duplicate recipient-region rows', 'Keep one per (activity, vocabulary, region)',
   (SELECT COUNT(*) FROM etl_rejected_row WHERE rule_code = 'R66'),
   'Composite primary key'),
  ('R67', 'Duplicate policy-marker rows', 'Keep one per (activity, vocabulary, marker)',
   (SELECT COUNT(*) FROM etl_rejected_row WHERE rule_code = 'R67'),
   'Composite primary key'),
  ('R68', 'Duplicate related-activity links', 'Keep one per (activity, related id, type)',
   (SELECT COUNT(*) FROM etl_rejected_row WHERE rule_code = 'R68'),
   'Composite primary key'),
  ('R69', 'Duplicate budget rows (identical in all stored columns)', 'Keep one',
   (SELECT COUNT(*) FROM etl_rejected_row WHERE rule_code = 'R69'),
   'Exact repeats'),
  ('R70', 'Organisations spelled several ways', 'Most frequent cleaned spelling = canonical_name; every other spelling stored in organisation_alias',
   (SELECT COUNT(*) FROM organisation_alias),
   'No donor counted twice because of a spelling difference'),
  ('R71', 'Organisation refs not in upper case', 'Identity key = UPPER(trimmed ref)',
   (SELECT COUNT(*) FROM stg_activity WHERE fn_nz(reporting_org_ref) IS NOT NULL AND (fn_nz(reporting_org_ref) COLLATE utf8mb4_bin) <> (UPPER(fn_nz(reporting_org_ref)) COLLATE utf8mb4_bin)) + (SELECT COUNT(*) FROM stg_participating_org WHERE fn_nz(org_ref) IS NOT NULL AND (fn_nz(org_ref) COLLATE utf8mb4_bin) <> (UPPER(fn_nz(org_ref)) COLLATE utf8mb4_bin)) + (SELECT COUNT(*) FROM stg_transaction WHERE fn_nz(provider_ref) IS NOT NULL AND (fn_nz(provider_ref) COLLATE utf8mb4_bin) <> (UPPER(fn_nz(provider_ref)) COLLATE utf8mb4_bin)) + (SELECT COUNT(*) FROM stg_transaction WHERE fn_nz(receiver_ref) IS NOT NULL AND (fn_nz(receiver_ref) COLLATE utf8mb4_bin) <> (UPPER(fn_nz(receiver_ref)) COLLATE utf8mb4_bin)),
   'Case variants of one ref become one organisation'),
  ('R72', 'Organisation reported with conflicting types', 'Most frequent valid type wins (ties: lowest code)',
   (SELECT COUNT(*) FROM (SELECT org_key FROM wrk_org_src WHERE org_type REGEXP '^[0-9]{1,3}$' AND CAST(org_type AS UNSIGNED) IN (SELECT org_type_code FROM ref_organisation_type) GROUP BY org_key HAVING COUNT(DISTINCT CAST(org_type AS UNSIGNED)) > 1) z),
   'One type per organisation; conflicting keys counted'),
  ('R73', 'Organisations without an IATI ref', 'Identified by cleaned name: key = ''NAME:'' + name',
   (SELECT COUNT(*) FROM organisation WHERE org_ref IS NULL),
   'Many receivers publish no ref; name is the only identity'),
  ('R74', 'Organisation rows created (all sources)', 'One row per identity',
   (SELECT COUNT(*) FROM organisation),
   'Informational: size of the organisation table'),
  ('R80', 'Scope: activity names Pakistan as recipient country', 'scope_basis = ''country''',
   (SELECT COUNT(*) FROM activity WHERE scope_basis = 'country'),
   'First rule that matches wins'),
  ('R81', 'Scope: a transaction of the activity names recipient country PK', 'scope_basis = ''tx_country''',
   (SELECT COUNT(*) FROM activity WHERE scope_basis = 'tx_country'),
   'Country only given at transaction level'),
  ('R82', 'Scope: a location inside the Pakistan bounding box', 'scope_basis = ''location''',
   (SELECT COUNT(*) FROM activity WHERE scope_basis = 'location'),
   'Located in Pakistan though no country tag'),
  ('R83', 'Scope: title mentions Pakistan', 'scope_basis = ''title''',
   (SELECT COUNT(*) FROM activity WHERE scope_basis = 'title'),
   'Weakest evidence; documented as such'),
  ('R84', 'Scope: no evidence of Pakistan', 'scope_basis = ''none'' (rows kept, flag is_pakistan_scope = 0)',
   (SELECT COUNT(*) FROM activity WHERE scope_basis = 'none'),
   'Group decision: keep all and flag'),
  ('R85', 'Related-activity links resolved inside this file', 'related_activity_id filled when the identifier exists in activity',
   (SELECT COUNT(*) FROM activity_relation WHERE related_activity_id IS NOT NULL),
   'Enables the recursive hierarchy query; unresolved links keep their identifier'),
  ('R90', 'contact-info elements (personal names, e-mails, phones)', 'Not extracted (shredder rule S3)',
   11196,
   'Data minimisation: no personal data is needed for any business question'),
  ('R91', 'Elements not loaded: results (18,371), document-link (28,170), planned-disbursement (4,831)', 'Out of scope; counted in xml_inventory.csv',
   51372,
   'Not needed by BQ1-BQ7; avoids an unreviewed 70-column load');


-- =====================================================================
-- STEP 8  drop work tables (comment this out if you want to inspect them)
-- =====================================================================
DROP TABLE IF EXISTS wrk_tx_rank, wrk_tx, wrk_budget, wrk_rel, wrk_pm, wrk_region, wrk_country, wrk_sector,
                     wrk_aorg, wrk_adate, wrk_org_canon, wrk_org_src, wrk_activity, wrk_activity_base;

SELECT 'transform finished - now run 03_verify.sql' AS status;
