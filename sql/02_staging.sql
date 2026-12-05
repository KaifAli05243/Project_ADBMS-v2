-- =====================================================================
-- 02_staging.sql   (MySQL 8.0+)   Project: IATI Aid Activities - Pakistan
-- Purpose : create RAW staging tables (everything stored as text exactly as shredded)
--           and bulk-load the CSVs produced by etl/00_xml_to_csv.py
-- Run order: AFTER 01_ddl.sql.  Collation of stg_* is utf8mb4_bin (byte-exact); final tables are utf8mb4_0900_ai_ci,
--            so Task 3 joins on text columns need an explicit COLLATE.
-- Note    : authored during Task 1 because profiling (profile.sql) runs on these
--           tables; Task 3 adds the row-count reconciliation on top of them.
-- Design  : stg_* = no PK/FK/CHECK on purpose (fidelity: never reject a raw row).
--           utf8mb4_bin collation = byte-exact comparisons (no silent case/accent merging).
--           activity_seq is the ONLY non-text column: a surrogate key made by the shredder,
--           needed because <iati-identifier> is NOT unique in the raw file.
-- =====================================================================
-- (v2) Non-destructive: 01_ddl.sql owns the database and the final tables; this script only (re)creates stg_* tables.
CREATE DATABASE IF NOT EXISTS iati_pk CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE iati_pk;

-- ---- one-time server/client prerequisites for LOAD DATA LOCAL INFILE ----
-- Server :  SET GLOBAL local_infile = 1;          (needs SUPER / SYSTEM_VARIABLES_ADMIN)
-- Workbench: Manage Connections > your connection > Advanced > Others:  OPT_LOCAL_INFILE=1
-- Check   :  SHOW VARIABLES LIKE 'local_infile';  -> ON

DROP TABLE IF EXISTS stg_activity;
CREATE TABLE stg_activity (
  activity_seq                 INT NOT NULL,
  iati_identifier              VARCHAR(255),
  last_updated_datetime        VARCHAR(255),
  xml_lang                     VARCHAR(255),
  default_currency             VARCHAR(255),
  hierarchy                    VARCHAR(255),
  humanitarian                 VARCHAR(255),
  linked_data_uri              VARCHAR(255),
  budget_not_provided          VARCHAR(255),
  reporting_org_ref            VARCHAR(255),
  reporting_org_type           VARCHAR(255),
  reporting_org_secondary      VARCHAR(255),
  reporting_org_name           TEXT,
  title                        TEXT,
  description_first            TEXT,
  activity_status_code         VARCHAR(255),
  activity_scope_code          VARCHAR(255),
  collaboration_type_code      VARCHAR(255),
  default_flow_type_code       VARCHAR(255),
  default_finance_type_code    VARCHAR(255),
  default_aid_type_code        VARCHAR(255),
  default_tied_status_code     VARCHAR(255),
  capital_spend_pct            VARCHAR(255),
  n_transactions               VARCHAR(255),
  n_title_narratives           VARCHAR(255)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

DROP TABLE IF EXISTS stg_activity_date;
CREATE TABLE stg_activity_date (
  activity_seq                 INT NOT NULL,
  date_type                    VARCHAR(255),
  iso_date                     VARCHAR(255)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

DROP TABLE IF EXISTS stg_participating_org;
CREATE TABLE stg_participating_org (
  activity_seq                 INT NOT NULL,
  org_ref                      VARCHAR(255),
  org_type                     VARCHAR(255),
  org_role                     VARCHAR(255),
  org_name                     TEXT,
  activity_id                  VARCHAR(255),
  crs_channel_code             VARCHAR(255)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

DROP TABLE IF EXISTS stg_sector;
CREATE TABLE stg_sector (
  activity_seq                 INT NOT NULL,
  sector_code                  VARCHAR(255),
  vocabulary                   VARCHAR(255),
  percentage                   VARCHAR(255),
  sector_name                  TEXT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

DROP TABLE IF EXISTS stg_recipient_country;
CREATE TABLE stg_recipient_country (
  activity_seq                 INT NOT NULL,
  country_code                 VARCHAR(255),
  percentage                   VARCHAR(255)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

DROP TABLE IF EXISTS stg_recipient_region;
CREATE TABLE stg_recipient_region (
  activity_seq                 INT NOT NULL,
  region_code                  VARCHAR(255),
  vocabulary                   VARCHAR(255),
  percentage                   VARCHAR(255),
  region_name                  TEXT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

DROP TABLE IF EXISTS stg_transaction;
CREATE TABLE stg_transaction (
  activity_seq                 INT NOT NULL,
  tx_ref                       TEXT,
  humanitarian                 VARCHAR(255),
  tx_type_code                 VARCHAR(255),
  tx_date                      VARCHAR(255),
  value_amount                 VARCHAR(255),
  value_currency               VARCHAR(255),
  value_date                   VARCHAR(255),
  provider_ref                 VARCHAR(255),
  provider_type                VARCHAR(255),
  provider_activity_id         VARCHAR(255),
  provider_name                TEXT,
  receiver_ref                 VARCHAR(255),
  receiver_type                VARCHAR(255),
  receiver_activity_id         TEXT,
  receiver_name                TEXT,
  tx_description               TEXT,
  aid_type_code                VARCHAR(255),
  finance_type_code            VARCHAR(255),
  flow_type_code               VARCHAR(255),
  tied_status_code             VARCHAR(255),
  disbursement_channel_code    VARCHAR(255),
  sector_code                  VARCHAR(255),
  recipient_country_code       VARCHAR(255),
  n_sectors                    VARCHAR(255),
  n_recipient_countries        VARCHAR(255)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

DROP TABLE IF EXISTS stg_budget;
CREATE TABLE stg_budget (
  activity_seq                 INT NOT NULL,
  budget_type                  VARCHAR(255),
  budget_status                VARCHAR(255),
  period_start                 VARCHAR(255),
  period_end                   VARCHAR(255),
  value_amount                 VARCHAR(255),
  value_currency               VARCHAR(255),
  value_date                   VARCHAR(255)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

DROP TABLE IF EXISTS stg_location;
CREATE TABLE stg_location (
  activity_seq                 INT NOT NULL,
  location_ref                 VARCHAR(255),
  location_name                TEXT,
  location_description         TEXT,
  location_reach_code          VARCHAR(255),
  location_id_vocab            VARCHAR(255),
  location_id_code             VARCHAR(255),
  admin_vocab                  VARCHAR(255),
  admin_level                  VARCHAR(255),
  admin_code                   VARCHAR(255),
  exactness_code               VARCHAR(255),
  location_class_code          VARCHAR(255),
  feature_designation_code     VARCHAR(255),
  point_srs                    VARCHAR(255),
  point_pos                    VARCHAR(255)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

DROP TABLE IF EXISTS stg_related_activity;
CREATE TABLE stg_related_activity (
  activity_seq                 INT NOT NULL,
  related_ref                  VARCHAR(255),
  related_type                 VARCHAR(255)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

DROP TABLE IF EXISTS stg_policy_marker;
CREATE TABLE stg_policy_marker (
  activity_seq                 INT NOT NULL,
  marker_code                  VARCHAR(255),
  vocabulary                   VARCHAR(255),
  significance                 VARCHAR(255),
  marker_name                  TEXT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_bin;

-- ---- bulk load.  Use forward slashes in paths, even on Windows ----
-- ⚠️ FILL IN: replace C:/iati_pk/csv_out/ below with the folder holding your shredded CSVs (find/replace all 11)

LOAD DATA LOCAL INFILE 'C:/iati_pk/csv_out/raw_activity.csv'   -- ⚠️ FILL IN path
  INTO TABLE stg_activity
  CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
  LINES TERMINATED BY '\n'
  IGNORE 1 LINES;
SHOW WARNINGS;

LOAD DATA LOCAL INFILE 'C:/iati_pk/csv_out/raw_activity_date.csv'   -- ⚠️ FILL IN path
  INTO TABLE stg_activity_date
  CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
  LINES TERMINATED BY '\n'
  IGNORE 1 LINES;
SHOW WARNINGS;

LOAD DATA LOCAL INFILE 'C:/iati_pk/csv_out/raw_participating_org.csv'   -- ⚠️ FILL IN path
  INTO TABLE stg_participating_org
  CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
  LINES TERMINATED BY '\n'
  IGNORE 1 LINES;
SHOW WARNINGS;

LOAD DATA LOCAL INFILE 'C:/iati_pk/csv_out/raw_sector.csv'   -- ⚠️ FILL IN path
  INTO TABLE stg_sector
  CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
  LINES TERMINATED BY '\n'
  IGNORE 1 LINES;
SHOW WARNINGS;

LOAD DATA LOCAL INFILE 'C:/iati_pk/csv_out/raw_recipient_country.csv'   -- ⚠️ FILL IN path
  INTO TABLE stg_recipient_country
  CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
  LINES TERMINATED BY '\n'
  IGNORE 1 LINES;
SHOW WARNINGS;

LOAD DATA LOCAL INFILE 'C:/iati_pk/csv_out/raw_recipient_region.csv'   -- ⚠️ FILL IN path
  INTO TABLE stg_recipient_region
  CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
  LINES TERMINATED BY '\n'
  IGNORE 1 LINES;
SHOW WARNINGS;

LOAD DATA LOCAL INFILE 'C:/iati_pk/csv_out/raw_transaction.csv'   -- ⚠️ FILL IN path
  INTO TABLE stg_transaction
  CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
  LINES TERMINATED BY '\n'
  IGNORE 1 LINES;
SHOW WARNINGS;

LOAD DATA LOCAL INFILE 'C:/iati_pk/csv_out/raw_budget.csv'   -- ⚠️ FILL IN path
  INTO TABLE stg_budget
  CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
  LINES TERMINATED BY '\n'
  IGNORE 1 LINES;
SHOW WARNINGS;

LOAD DATA LOCAL INFILE 'C:/iati_pk/csv_out/raw_location.csv'   -- ⚠️ FILL IN path
  INTO TABLE stg_location
  CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
  LINES TERMINATED BY '\n'
  IGNORE 1 LINES;
SHOW WARNINGS;

LOAD DATA LOCAL INFILE 'C:/iati_pk/csv_out/raw_related_activity.csv'   -- ⚠️ FILL IN path
  INTO TABLE stg_related_activity
  CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
  LINES TERMINATED BY '\n'
  IGNORE 1 LINES;
SHOW WARNINGS;

LOAD DATA LOCAL INFILE 'C:/iati_pk/csv_out/raw_policy_marker.csv'   -- ⚠️ FILL IN path
  INTO TABLE stg_policy_marker
  CHARACTER SET utf8mb4
  FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"' ESCAPED BY ''
  LINES TERMINATED BY '\n'
  IGNORE 1 LINES;
SHOW WARNINGS;

-- helper indexes (staging only; speed up profiling joins)
CREATE INDEX ix_stg_act_seq   ON stg_activity(activity_seq);
CREATE INDEX ix_stg_tx_seq    ON stg_transaction(activity_seq);
CREATE INDEX ix_stg_sec_seq   ON stg_sector(activity_seq);
CREATE INDEX ix_stg_rc_seq    ON stg_recipient_country(activity_seq);
CREATE INDEX ix_stg_bud_seq   ON stg_budget(activity_seq);
CREATE INDEX ix_stg_loc_seq   ON stg_location(activity_seq);

-- ---- quick count check vs shred_manifest.csv (expected values for the FULL file) ----
SELECT 'stg_activity' t, COUNT(*) n, 11163 expected FROM stg_activity UNION ALL
SELECT 'stg_activity_date',COUNT(*),36843 FROM stg_activity_date UNION ALL
SELECT 'stg_participating_org',COUNT(*),43466 FROM stg_participating_org UNION ALL
SELECT 'stg_sector',COUNT(*),23411 FROM stg_sector UNION ALL
SELECT 'stg_recipient_country',COUNT(*),30938 FROM stg_recipient_country UNION ALL
SELECT 'stg_recipient_region',COUNT(*),2810 FROM stg_recipient_region UNION ALL
SELECT 'stg_transaction',COUNT(*),330095 FROM stg_transaction UNION ALL
SELECT 'stg_budget',COUNT(*),55861 FROM stg_budget UNION ALL
SELECT 'stg_location',COUNT(*),34017 FROM stg_location UNION ALL
SELECT 'stg_related_activity',COUNT(*),50374 FROM stg_related_activity UNION ALL
SELECT 'stg_policy_marker',COUNT(*),22546 FROM stg_policy_marker;
