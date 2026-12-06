-- =====================================================================
-- 01_ddl.sql    (MySQL 8.0.16+; written for 8.0.46)    VERSION v2 (see docs/normalisation_notes.md change log)
-- Project : IATI Aid Activities - Pakistan   | Group 04, Section B
-- Task 2  : Normalised schema (3NF, BCNF where practical) + constraints
-- Run order: 01_ddl.sql  ->  02_staging.sql  ->  03_transform.sql ...
-- Safe to re-run: drops ONLY the final tables listed below; stg_* tables are NOT touched.
--
-- LAYERS
--   stg_*          raw text copy of the XML (02_staging.sql)            - fidelity
--   ref_*          code lists (lookup tables)                            - integrity
--   core tables    organisation, activity, aid_transaction, ...         - 3NF model
--   activity_financial_summary   deliberate DENORMALISATION (see normalisation_notes.md)
--   etl_*          transformation log, rejected rows, reconciliation     - proof nothing is lost
--
-- DESIGN RULES (justified in normalisation_notes.md)
--   * Bad values are never silently kept in a typed column: they become NULL + a flag/log row
--     (fidelity vs cleanliness). The raw value always survives in stg_*.
--   * CHECK constraints guard small code domains and numeric ranges (enforced from 8.0.16).
--   * No FX conversion is stored: every amount keeps its native currency (transparency).
--   * Table names avoid reserved/keyword clashes (aid_transaction, activity_location).
-- =====================================================================
CREATE DATABASE IF NOT EXISTS iati_pk CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE iati_pk;

SET @old_fk = @@FOREIGN_KEY_CHECKS;
SET FOREIGN_KEY_CHECKS = 0;
DROP TABLE IF EXISTS etl_row_reconciliation, etl_rejected_row, etl_transformation_log,
  activity_financial_summary, activity_location, aid_transaction, activity_budget,
  activity_relation, activity_policy_marker, activity_region, activity_country,
  activity_sector, activity_org, activity_date, activity, organisation_alias, organisation,
  ref_code_alias, ref_collaboration_type, ref_flow_type, ref_finance_type, ref_aid_type,
  ref_policy_marker, ref_region, ref_sector, ref_country, ref_currency,
  ref_activity_date_type, ref_organisation_role, ref_organisation_type,
  ref_transaction_type, ref_activity_status;
SET FOREIGN_KEY_CHECKS = @old_fk;

-- =====================================================================
-- A. REFERENCE (CODE-LIST) TABLES
-- =====================================================================
CREATE TABLE ref_activity_status (
  status_code   TINYINT UNSIGNED NOT NULL,
  label         VARCHAR(60)      NOT NULL,
  PRIMARY KEY (status_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ref_transaction_type (
  tx_type_code  TINYINT UNSIGNED NOT NULL,
  label         VARCHAR(60)      NOT NULL,
  flow_class    ENUM('commitment','disbursement','expenditure','incoming','repayment','other') NOT NULL DEFAULT 'other',
  PRIMARY KEY (tx_type_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ref_organisation_type (
  org_type_code TINYINT UNSIGNED NOT NULL,
  label         VARCHAR(80)      NOT NULL,
  PRIMARY KEY (org_type_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ref_organisation_role (
  role_code     TINYINT UNSIGNED NOT NULL,
  label         VARCHAR(40)      NOT NULL,
  PRIMARY KEY (role_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ref_activity_date_type (
  date_type_code TINYINT UNSIGNED NOT NULL,
  label          VARCHAR(40)      NOT NULL,
  PRIMARY KEY (date_type_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ref_currency (
  currency_code CHAR(3)      NOT NULL,                 -- ISO 4217
  currency_name VARCHAR(80)  NULL,
  is_iso_valid  TINYINT(1)   NOT NULL DEFAULT 1,       -- 0 = seen in data but not an ISO code (e.g. typo)
  PRIMARY KEY (currency_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ref_country (
  country_code  CHAR(2)      NOT NULL,                 -- ISO 3166-1 alpha-2
  country_name  VARCHAR(100) NULL,                     -- ⚠️ FILL IN later (optional): names are not in the XML
  PRIMARY KEY (country_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ref_sector (
  vocabulary_code VARCHAR(5)    NOT NULL,              -- IATI SectorVocabulary (1 = DAC 5-digit, 2 = DAC 3-digit, 98/99 = publisher)
  sector_code     VARCHAR(100)  NOT NULL,
  sector_name     VARCHAR(1100) NULL,                  -- first cleaned name seen (see transformation log)
  PRIMARY KEY (vocabulary_code, sector_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ref_region (
  vocabulary_code VARCHAR(5)   NOT NULL,
  region_code     VARCHAR(40)  NOT NULL,
  region_name     VARCHAR(300) NULL,
  PRIMARY KEY (vocabulary_code, region_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ref_policy_marker (
  vocabulary_code VARCHAR(5)   NOT NULL,
  marker_code     VARCHAR(120) NOT NULL,
  marker_name     VARCHAR(400) NULL,
  PRIMARY KEY (vocabulary_code, marker_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ref_aid_type (
  aid_type_code VARCHAR(10)  NOT NULL,                 -- e.g. C01, B03; legacy numerics also occur in the data
  label         VARCHAR(200) NULL,
  is_standard   TINYINT(1)   NOT NULL DEFAULT 1,       -- 0 = observed in data but not in the standard list
  PRIMARY KEY (aid_type_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ref_finance_type (
  finance_type_code SMALLINT UNSIGNED NOT NULL,        -- e.g. 110 standard grant, 421 standard loan
  label             VARCHAR(200) NULL,
  is_standard       TINYINT(1)   NOT NULL DEFAULT 1,
  PRIMARY KEY (finance_type_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ref_flow_type (
  flow_type_code SMALLINT UNSIGNED NOT NULL,
  label          VARCHAR(100) NOT NULL,
  PRIMARY KEY (flow_type_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE ref_collaboration_type (
  collaboration_type_code TINYINT UNSIGNED NOT NULL,
  label                   VARCHAR(100)     NOT NULL,
  PRIMARY KEY (collaboration_type_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- data-driven mapping of legacy / mis-spelled codes -> canonical codes (used by 03_transform.sql)
CREATE TABLE ref_code_alias (
  codelist        VARCHAR(40)  NOT NULL,
  legacy_value    VARCHAR(60)  NOT NULL,
  canonical_value VARCHAR(60)  NULL,                   -- NULL = value is invalid, set to NULL downstream
  note            VARCHAR(200) NULL,
  PRIMARY KEY (codelist, legacy_value)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =====================================================================
-- B. ORGANISATIONS
-- =====================================================================
CREATE TABLE organisation (
  org_id          INT UNSIGNED  NOT NULL AUTO_INCREMENT,
  org_key         VARCHAR(200)  CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,   -- UPPER(TRIM(ref)) or 'NAME:'+name when no ref
  org_ref         VARCHAR(100)  NULL,                  -- IATI organisation identifier, upper-cased
  canonical_name  VARCHAR(1100) NOT NULL,              -- most frequent spelling
  org_type_code   TINYINT UNSIGNED NULL,               -- most frequently reported type
  is_publisher    TINYINT(1)    NOT NULL DEFAULT 0,    -- 1 = appears as <reporting-org>
  PRIMARY KEY (org_id),
  UNIQUE KEY uq_organisation_key (org_key),
  UNIQUE KEY uq_organisation_ref (org_ref),            -- several NULLs allowed (name-only organisations)
  CONSTRAINT fk_organisation_type FOREIGN KEY (org_type_code) REFERENCES ref_organisation_type (org_type_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE organisation_alias (                      -- other spellings of the same organisation
  alias_id    INT UNSIGNED NOT NULL AUTO_INCREMENT,
  org_id      INT UNSIGNED NOT NULL,
  alias_name  VARCHAR(1100) NOT NULL,
  alias_md5   CHAR(32) GENERATED ALWAYS AS (MD5(alias_name)) STORED,   -- lets us UNIQUE-index long text
  PRIMARY KEY (alias_id),
  UNIQUE KEY uq_alias_org_md5 (org_id, alias_md5),
  CONSTRAINT fk_alias_org FOREIGN KEY (org_id) REFERENCES organisation (org_id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =====================================================================
-- C. ACTIVITY (one row per unique iati-identifier) AND ITS 1:N CHILDREN
-- =====================================================================
CREATE TABLE activity (
  activity_id              INT UNSIGNED NOT NULL AUTO_INCREMENT,
  source_seq               INT UNSIGNED NOT NULL,       -- stg_activity.activity_seq of the row kept (lineage)
  iati_identifier          VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,  -- exact, case-sensitive
  reporting_org_id         INT UNSIGNED NOT NULL,
  is_secondary_reporter    TINYINT(1)   NULL,
  title                    VARCHAR(600) NOT NULL DEFAULT '(untitled)',
  description              TEXT         NULL,
  status_code              TINYINT UNSIGNED NOT NULL,
  default_currency         CHAR(3)      NULL,
  hierarchy_level          TINYINT UNSIGNED NULL,
  is_humanitarian          TINYINT(1)   NULL,
  collaboration_type_code  TINYINT UNSIGNED NULL,
  default_aid_type_code    VARCHAR(10)  NULL,
  default_finance_type_code SMALLINT UNSIGNED NULL,
  default_flow_type_code   SMALLINT UNSIGNED NULL,
  default_tied_status_code TINYINT UNSIGNED NULL,
  activity_scope_code      TINYINT UNSIGNED NULL,
  capital_spend_pct        DECIMAL(5,2) NULL,
  last_updated_at          DATETIME     NULL,
  scope_basis              ENUM('country','tx_country','location','title','none') NOT NULL DEFAULT 'none',  -- WHY it is in scope (first rule that matched; set in 03_transform.sql)
  is_pakistan_scope        TINYINT(1) GENERATED ALWAYS AS (scope_basis <> 'none') STORED,                    -- derived flag: can never disagree with scope_basis
  dq_note                  VARCHAR(255) NULL,                 -- free-text data-quality remark from ETL
  loaded_at                TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (activity_id),
  UNIQUE KEY uq_activity_identifier (iati_identifier),
  UNIQUE KEY uq_activity_source_seq (source_seq),
  CONSTRAINT fk_activity_reporting_org FOREIGN KEY (reporting_org_id)         REFERENCES organisation (org_id),
  CONSTRAINT fk_activity_status        FOREIGN KEY (status_code)              REFERENCES ref_activity_status (status_code),
  CONSTRAINT fk_activity_currency      FOREIGN KEY (default_currency)         REFERENCES ref_currency (currency_code),
  CONSTRAINT fk_activity_collab        FOREIGN KEY (collaboration_type_code)  REFERENCES ref_collaboration_type (collaboration_type_code),
  CONSTRAINT fk_activity_aid_type      FOREIGN KEY (default_aid_type_code)    REFERENCES ref_aid_type (aid_type_code),
  CONSTRAINT fk_activity_finance_type  FOREIGN KEY (default_finance_type_code) REFERENCES ref_finance_type (finance_type_code),
  CONSTRAINT fk_activity_flow_type     FOREIGN KEY (default_flow_type_code)   REFERENCES ref_flow_type (flow_type_code),
  CONSTRAINT ck_activity_hierarchy CHECK (hierarchy_level IS NULL OR hierarchy_level BETWEEN 1 AND 5),
  CONSTRAINT ck_activity_tied      CHECK (default_tied_status_code IS NULL OR default_tied_status_code IN (3,4,5)),
  CONSTRAINT ck_activity_scope     CHECK (activity_scope_code IS NULL OR activity_scope_code BETWEEN 1 AND 8),
  CONSTRAINT ck_activity_capital   CHECK (capital_spend_pct IS NULL OR capital_spend_pct BETWEEN 0 AND 100),
  CONSTRAINT ck_activity_title     CHECK (CHAR_LENGTH(TRIM(title)) > 0),
  CONSTRAINT ck_activity_bool1     CHECK (is_humanitarian IS NULL OR is_humanitarian IN (0,1))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE activity_date (
  activity_date_id INT UNSIGNED NOT NULL AUTO_INCREMENT,
  activity_id      INT UNSIGNED NOT NULL,
  date_type_code   TINYINT UNSIGNED NOT NULL,           -- 1 planned start, 2 actual start, 3 planned end, 4 actual end
  date_value       DATE NULL,                           -- NULL when the source value was a placeholder (1900-01-01, 9999-12-31)
  is_placeholder   TINYINT(1) NOT NULL DEFAULT 0,
  PRIMARY KEY (activity_date_id),
  CONSTRAINT fk_adate_activity FOREIGN KEY (activity_id)    REFERENCES activity (activity_id) ON DELETE CASCADE,
  CONSTRAINT fk_adate_type     FOREIGN KEY (date_type_code) REFERENCES ref_activity_date_type (date_type_code),
  CONSTRAINT ck_adate_value    CHECK (date_value IS NOT NULL OR is_placeholder = 1)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE activity_org (                             -- M:N activity <-> organisation, with a ROLE
  activity_id          INT UNSIGNED     NOT NULL,
  org_id               INT UNSIGNED     NOT NULL,
  role_code            TINYINT UNSIGNED NOT NULL,        -- 1 funding, 2 accountable, 3 extending, 4 implementing
  crs_channel_code     VARCHAR(10)      NULL,
  partner_activity_ref VARCHAR(100)     NULL,
  PRIMARY KEY (activity_id, org_id, role_code),
  CONSTRAINT fk_aorg_activity FOREIGN KEY (activity_id) REFERENCES activity (activity_id) ON DELETE CASCADE,
  CONSTRAINT fk_aorg_org      FOREIGN KEY (org_id)      REFERENCES organisation (org_id),
  CONSTRAINT fk_aorg_role     FOREIGN KEY (role_code)   REFERENCES ref_organisation_role (role_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE activity_sector (
  activity_id      INT UNSIGNED NOT NULL,
  vocabulary_code  VARCHAR(5)   NOT NULL,
  sector_code      VARCHAR(100) NOT NULL,
  percentage       DECIMAL(6,2) NULL,                   -- out-of-range source values (-4.5, 104.5) become NULL + log
  PRIMARY KEY (activity_id, vocabulary_code, sector_code),
  CONSTRAINT fk_asector_activity FOREIGN KEY (activity_id) REFERENCES activity (activity_id) ON DELETE CASCADE,
  CONSTRAINT fk_asector_sector   FOREIGN KEY (vocabulary_code, sector_code) REFERENCES ref_sector (vocabulary_code, sector_code),
  CONSTRAINT ck_asector_pct CHECK (percentage IS NULL OR percentage BETWEEN 0 AND 100)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE activity_country (
  activity_id   INT UNSIGNED NOT NULL,
  country_code  CHAR(2)      NOT NULL,
  percentage    DECIMAL(6,2) NULL,
  PRIMARY KEY (activity_id, country_code),
  KEY ix_acountry_country (country_code),
  CONSTRAINT fk_acountry_activity FOREIGN KEY (activity_id)  REFERENCES activity (activity_id) ON DELETE CASCADE,
  CONSTRAINT fk_acountry_country  FOREIGN KEY (country_code) REFERENCES ref_country (country_code),
  CONSTRAINT ck_acountry_pct CHECK (percentage IS NULL OR percentage BETWEEN 0 AND 100)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE activity_region (
  activity_id      INT UNSIGNED NOT NULL,
  vocabulary_code  VARCHAR(5)   NOT NULL,
  region_code      VARCHAR(40)  NOT NULL,
  percentage       DECIMAL(6,2) NULL,                   -- 2 source rows exceed 100 -> NULL + log
  PRIMARY KEY (activity_id, vocabulary_code, region_code),
  CONSTRAINT fk_aregion_activity FOREIGN KEY (activity_id) REFERENCES activity (activity_id) ON DELETE CASCADE,
  CONSTRAINT fk_aregion_region   FOREIGN KEY (vocabulary_code, region_code) REFERENCES ref_region (vocabulary_code, region_code),
  CONSTRAINT ck_aregion_pct CHECK (percentage IS NULL OR percentage BETWEEN 0 AND 100)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE activity_policy_marker (
  activity_id      INT UNSIGNED NOT NULL,
  vocabulary_code  VARCHAR(5)   NOT NULL,
  marker_code      VARCHAR(120) NOT NULL,
  significance     TINYINT UNSIGNED NULL,               -- 0 none, 1 significant, 2 principal; source has stray 3 and 4
  PRIMARY KEY (activity_id, vocabulary_code, marker_code),
  CONSTRAINT fk_apm_activity FOREIGN KEY (activity_id) REFERENCES activity (activity_id) ON DELETE CASCADE,
  CONSTRAINT fk_apm_marker   FOREIGN KEY (vocabulary_code, marker_code) REFERENCES ref_policy_marker (vocabulary_code, marker_code),
  CONSTRAINT ck_apm_signif CHECK (significance IS NULL OR significance IN (0,1,2))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE activity_relation (                        -- parent / child / sibling links -> recursive CTE in Task 4
  activity_id          INT UNSIGNED NOT NULL,
  related_identifier   VARCHAR(150) CHARACTER SET utf8mb4 COLLATE utf8mb4_bin NOT NULL,
  relation_type_code   TINYINT UNSIGNED NOT NULL,       -- 1 parent, 2 child, 3 sibling, 4 co-funded, 5 third party
  related_activity_id  INT UNSIGNED NULL,               -- NULL when the related activity is not in this file (≈42 % of links)
  PRIMARY KEY (activity_id, related_identifier, relation_type_code),
  KEY ix_arel_related (related_activity_id),
  CONSTRAINT fk_arel_activity FOREIGN KEY (activity_id)         REFERENCES activity (activity_id) ON DELETE CASCADE,
  CONSTRAINT fk_arel_related  FOREIGN KEY (related_activity_id) REFERENCES activity (activity_id) ON DELETE SET NULL,
  CONSTRAINT ck_arel_type CHECK (relation_type_code BETWEEN 1 AND 5)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE activity_budget (
  budget_id          INT UNSIGNED  NOT NULL AUTO_INCREMENT,
  activity_id        INT UNSIGNED  NOT NULL,
  budget_type        TINYINT UNSIGNED NULL,             -- 1 original, 2 revised (blank in 2,214 source rows)
  budget_status      TINYINT UNSIGNED NULL,             -- 1 indicative, 2 committed
  period_start       DATE          NOT NULL,
  period_end         DATE          NOT NULL,
  amount             DECIMAL(20,2) NOT NULL,            -- may be negative (1,185 source rows)
  currency_code      CHAR(3)       NULL,
  currency_inherited TINYINT(1)    NOT NULL DEFAULT 0,  -- 1 = currency taken from activity default
  value_date         DATE          NULL,
  is_date_suspect    TINYINT(1)    NOT NULL DEFAULT 0,  -- 1 = end < start (54 rows) or placeholder date
  PRIMARY KEY (budget_id),
  CONSTRAINT fk_budget_activity FOREIGN KEY (activity_id)   REFERENCES activity (activity_id) ON DELETE CASCADE,
  CONSTRAINT fk_budget_currency FOREIGN KEY (currency_code) REFERENCES ref_currency (currency_code),
  CONSTRAINT ck_budget_type   CHECK (budget_type   IS NULL OR budget_type   IN (1,2)),
  CONSTRAINT ck_budget_status CHECK (budget_status IS NULL OR budget_status IN (1,2)),
  CONSTRAINT ck_budget_period CHECK (is_date_suspect = 1 OR period_end >= period_start)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =====================================================================
-- D. TRANSACTIONS  (the fact table, ≈330 k rows)
-- =====================================================================
CREATE TABLE aid_transaction (
  tx_id                     INT UNSIGNED  NOT NULL AUTO_INCREMENT,
  activity_id               INT UNSIGNED  NOT NULL,
  tx_ref                    VARCHAR(255)  NULL,          -- publisher ref; NOT unique in the source (kept for traceability)
  tx_type_code              TINYINT UNSIGNED NOT NULL,   -- canonical 1-13 (legacy D/C mapped via ref_code_alias)
  tx_date                   DATE          NOT NULL,
  amount                    DECIMAL(20,2) NOT NULL,      -- native currency; negative = reversal; max seen 2.07e11 (KRW)
  currency_code             CHAR(3)       NOT NULL,
  currency_inherited        TINYINT(1)    NOT NULL DEFAULT 0,   -- 1 = blank in source, taken from activity.default_currency
  value_date                DATE          NULL,
  provider_org_id           INT UNSIGNED  NULL,            -- 59,175 source rows give no provider at all
  receiver_org_id           INT UNSIGNED  NULL,            -- 80,686 source rows give no receiver at all
  provider_activity_ref     VARCHAR(100)  NULL,
  receiver_activity_ref     VARCHAR(160)  NULL,
  description               TEXT          NULL,
  aid_type_code             VARCHAR(10)   NULL,
  finance_type_code         SMALLINT UNSIGNED NULL,
  flow_type_code            SMALLINT UNSIGNED NULL,
  tied_status_code          TINYINT UNSIGNED NULL,
  disbursement_channel_code TINYINT UNSIGNED NULL,
  sector_code               VARCHAR(100)  NULL,            -- first transaction-level sector; vocabulary not captured -> no FK (8 % of rows)
  recipient_country_code    CHAR(2)       NULL,
  is_humanitarian           TINYINT(1)    NULL,
  is_date_suspect           TINYINT(1)    NOT NULL DEFAULT 0,   -- 1 = date before 1990 or after the file date
  is_amount_outlier         TINYINT(1)    NOT NULL DEFAULT 0,   -- 1 = |amount| extreme for its currency (log10 z-score > 3); kept, never deleted
  tx_year                   SMALLINT GENERATED ALWAYS AS (YEAR(tx_date)) STORED,   -- derived column, indexed for time queries
  PRIMARY KEY (tx_id),
  CONSTRAINT fk_tx_activity  FOREIGN KEY (activity_id)            REFERENCES activity (activity_id) ON DELETE CASCADE,
  CONSTRAINT fk_tx_type      FOREIGN KEY (tx_type_code)           REFERENCES ref_transaction_type (tx_type_code),
  CONSTRAINT fk_tx_currency  FOREIGN KEY (currency_code)          REFERENCES ref_currency (currency_code),
  CONSTRAINT fk_tx_provider  FOREIGN KEY (provider_org_id)        REFERENCES organisation (org_id),
  CONSTRAINT fk_tx_receiver  FOREIGN KEY (receiver_org_id)        REFERENCES organisation (org_id),
  CONSTRAINT fk_tx_aid_type  FOREIGN KEY (aid_type_code)          REFERENCES ref_aid_type (aid_type_code),
  CONSTRAINT fk_tx_finance   FOREIGN KEY (finance_type_code)      REFERENCES ref_finance_type (finance_type_code),
  CONSTRAINT fk_tx_flow      FOREIGN KEY (flow_type_code)         REFERENCES ref_flow_type (flow_type_code),
  CONSTRAINT fk_tx_country   FOREIGN KEY (recipient_country_code) REFERENCES ref_country (country_code),
  CONSTRAINT ck_tx_date      CHECK (tx_date >= '1900-01-01'),
  CONSTRAINT ck_tx_tied      CHECK (tied_status_code IS NULL OR tied_status_code IN (3,4,5)),
  CONSTRAINT ck_tx_channel   CHECK (disbursement_channel_code IS NULL OR disbursement_channel_code BETWEEN 1 AND 4),
  CONSTRAINT ck_tx_bool      CHECK (is_humanitarian IS NULL OR is_humanitarian IN (0,1))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =====================================================================
-- E. LOCATIONS
-- =====================================================================
CREATE TABLE activity_location (
  location_id          INT UNSIGNED NOT NULL AUTO_INCREMENT,
  activity_id          INT UNSIGNED NOT NULL,
  location_ref         VARCHAR(100) NULL,
  location_name        TEXT         NULL,
  location_description TEXT         NULL,
  reach_code           TINYINT UNSIGNED NULL,            -- 1 activity here, 2 beneficiaries here
  gazetteer_vocab      VARCHAR(5)   NULL,
  gazetteer_code       VARCHAR(100) NULL,
  admin_vocab          VARCHAR(5)   NULL,
  admin_level          TINYINT UNSIGNED NULL,
  admin_code           VARCHAR(100) NULL,
  exactness_code       TINYINT UNSIGNED NULL,            -- 1 exact, 2 approximate
  location_class_code  TINYINT UNSIGNED NULL,            -- 1 admin region, 2 populated place, 3 structure, 4 other
  feature_designation  VARCHAR(40)  NULL,
  latitude             DECIMAL(10,7) NULL,               -- WGS-84 (EPSG:4326); parsed from "<lat> <lon>"
  longitude            DECIMAL(10,7) NULL,
  is_coord_suspect     TINYINT(1)   NOT NULL DEFAULT 0,  -- 1 = unparsable / out of range / lat-lon swapped in source
  in_pk_bbox           TINYINT(1) GENERATED ALWAYS AS (
                         CASE WHEN latitude IS NULL OR longitude IS NULL THEN NULL
                              WHEN latitude BETWEEN 23.5 AND 37.2 AND longitude BETWEEN 60.8 AND 77.9 THEN 1
                              ELSE 0 END) STORED,         -- rough Pakistan bounding box; derived, never edited by hand
  PRIMARY KEY (location_id),
  CONSTRAINT fk_loc_activity FOREIGN KEY (activity_id) REFERENCES activity (activity_id) ON DELETE CASCADE,
  CONSTRAINT ck_loc_lat   CHECK (latitude  IS NULL OR latitude  BETWEEN -90  AND 90),
  CONSTRAINT ck_loc_lon   CHECK (longitude IS NULL OR longitude BETWEEN -180 AND 180),
  CONSTRAINT ck_loc_pair  CHECK ((latitude IS NULL) = (longitude IS NULL)),
  CONSTRAINT ck_loc_reach CHECK (reach_code     IS NULL OR reach_code     IN (1,2)),
  CONSTRAINT ck_loc_exact CHECK (exactness_code IS NULL OR exactness_code IN (1,2)),
  CONSTRAINT ck_loc_class CHECK (location_class_code IS NULL OR location_class_code BETWEEN 1 AND 4),
  CONSTRAINT ck_loc_level CHECK (admin_level IS NULL OR admin_level BETWEEN 0 AND 5)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =====================================================================
-- F. DELIBERATE DENORMALISATION: per-activity financial summary
--    (redundant by design: every value can be recomputed from aid_transaction)
--    Maintained by: initial load in 03_transform.sql, then triggers in 09_triggers.sql (Task 6).
--    Only transactions whose currency is USD are summed -> no hidden FX conversion.
-- =====================================================================
CREATE TABLE activity_financial_summary (
  activity_id         INT UNSIGNED  NOT NULL,
  n_transactions      INT UNSIGNED  NOT NULL DEFAULT 0,
  n_usd_transactions  INT UNSIGNED  NOT NULL DEFAULT 0,
  usd_incoming_funds  DECIMAL(20,2) NOT NULL DEFAULT 0,   -- tx type 1
  usd_commitment      DECIMAL(20,2) NOT NULL DEFAULT 0,   -- tx type 2 (outgoing commitment)
  usd_disbursement    DECIMAL(20,2) NOT NULL DEFAULT 0,   -- tx type 3
  usd_expenditure     DECIMAL(20,2) NOT NULL DEFAULT 0,   -- tx type 4
  first_tx_date       DATE NULL,
  last_tx_date        DATE NULL,
  delivery_rate       DECIMAL(20,4) GENERATED ALWAYS AS (
                         CASE WHEN usd_commitment > 0 THEN usd_disbursement / usd_commitment ELSE NULL END) STORED,
  refreshed_at        TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (activity_id),
  CONSTRAINT fk_afs_activity FOREIGN KEY (activity_id) REFERENCES activity (activity_id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =====================================================================
-- G. ETL CONTROL TABLES  (Task 3 fills them; they are part of the schema so the proof lives in the DB)
-- =====================================================================
CREATE TABLE etl_transformation_log (
  log_id         INT UNSIGNED NOT NULL AUTO_INCREMENT,
  rule_code      VARCHAR(20)  NOT NULL,                  -- e.g. R01, R02 ... referenced in the report
  problem        VARCHAR(300) NOT NULL,
  rule_applied   TEXT         NOT NULL,
  rows_affected  BIGINT UNSIGNED NOT NULL DEFAULT 0,
  reason         TEXT         NOT NULL,
  run_at         TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (log_id),
  UNIQUE KEY uq_log_rule (rule_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE etl_rejected_row (                        -- rows NOT carried into final tables (duplicates etc.) - never silently dropped
  reject_id     INT UNSIGNED NOT NULL AUTO_INCREMENT,
  source_table  VARCHAR(40)  NOT NULL,
  source_seq    INT UNSIGNED NOT NULL,                   -- activity_seq in the staging table
  row_key       VARCHAR(300) NULL,                       -- human-readable key of the rejected row
  rule_code     VARCHAR(20)  NOT NULL,
  reason        VARCHAR(300) NOT NULL,
  rejected_at   TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (reject_id),
  KEY ix_reject_rule (rule_code, source_table)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE etl_row_reconciliation (                  -- raw -> staging -> final proof
  recon_id         INT UNSIGNED NOT NULL AUTO_INCREMENT,
  source_table     VARCHAR(40)  NOT NULL,
  final_table      VARCHAR(40)  NOT NULL,
  raw_rows         BIGINT UNSIGNED NOT NULL,             -- from shred_manifest.csv
  staging_rows     BIGINT UNSIGNED NOT NULL,
  final_rows       BIGINT UNSIGNED NOT NULL,
  rejected_rows    BIGINT UNSIGNED NOT NULL DEFAULT 0,   -- in etl_rejected_row
  merged_rows      BIGINT UNSIGNED NOT NULL DEFAULT 0,   -- collapsed into another row on purpose (e.g. summed percentages)
  unexplained_rows BIGINT GENERATED ALWAYS AS (CAST(staging_rows AS SIGNED) - CAST(final_rows AS SIGNED)
                       - CAST(rejected_rows AS SIGNED) - CAST(merged_rows AS SIGNED)) STORED,   -- MUST be 0
  checked_at       TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (recon_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- =====================================================================
-- H. SEED DATA FOR CODE LISTS  (⚠️ labels typed from the IATI 2.03 standard - verify before submission)
--    Codes seen in the data but missing here are added by 03_transform.sql with is_standard = 0 / is_iso_valid = 0.
-- =====================================================================
INSERT INTO ref_activity_status VALUES
 (1,'Pipeline / identification'),(2,'Implementation'),(3,'Finalisation'),(4,'Closed'),(5,'Cancelled'),(6,'Suspended');

INSERT INTO ref_transaction_type VALUES
 (1,'Incoming funds','incoming'),(2,'Outgoing commitment','commitment'),(3,'Disbursement','disbursement'),
 (4,'Expenditure','expenditure'),(5,'Interest payment','repayment'),(6,'Loan repayment','repayment'),
 (7,'Reimbursement','other'),(8,'Purchase of equity','other'),(9,'Sale of equity','other'),
 (10,'Credit guarantee','other'),(11,'Incoming commitment','commitment'),(12,'Outgoing pledge','commitment'),
 (13,'Incoming pledge','commitment');

INSERT INTO ref_organisation_type VALUES
 (10,'Government'),(11,'Local government'),(15,'Other public sector'),(21,'International NGO'),
 (22,'National NGO'),(23,'Regional NGO'),(24,'Partner-country based NGO'),(30,'Public-private partnership'),
 (40,'Multilateral'),(60,'Foundation'),(70,'Private sector'),(71,'Private sector in provider country'),
 (72,'Private sector in aid-recipient country'),(73,'Private sector in third country'),
 (80,'Academic, training and research'),(90,'Other');

INSERT INTO ref_organisation_role VALUES (1,'Funding'),(2,'Accountable'),(3,'Extending'),(4,'Implementing');

INSERT INTO ref_activity_date_type VALUES (1,'Planned start'),(2,'Actual start'),(3,'Planned end'),(4,'Actual end');

INSERT INTO ref_collaboration_type VALUES
 (1,'Bilateral'),(2,'Multilateral (inflows)'),(3,'Bilateral, core contributions to NGOs'),
 (4,'Multilateral outflows'),(6,'Private sector outflows'),(7,'Bilateral, ex-post reporting on NGOs'),(8,'Bilateral, triangular co-operation');

INSERT INTO ref_flow_type VALUES
 (10,'ODA'),(20,'OOF'),(21,'Non-export credit OOF'),(22,'Officially supported export credits'),
 (30,'Private grants'),(35,'Private market'),(36,'Private foreign direct investment'),
 (37,'Other private flows at market terms'),(40,'Non flow'),(50,'Other flows (not generally reportable)');

INSERT INTO ref_aid_type (aid_type_code,label) VALUES
 ('A01','General budget support'),('A02','Sector budget support'),
 ('B01','Core support to NGOs, other private bodies, PPPs and research institutes'),
 ('B02','Core contributions to multilateral institutions'),
 ('B03','Contributions to specific-purpose programmes and funds managed by implementing partners'),
 ('B04','Basket funds / pooled funding'),('C01','Project-type interventions'),
 ('D01','Donor country personnel'),('D02','Other technical assistance'),('E01','Scholarships / student costs in donor countries'),
 ('E02','Imputed student costs'),('F01','Debt relief'),('G01','Administrative costs not included elsewhere'),
 ('H01','Development awareness'),('H02','Refugees in donor countries');

INSERT INTO ref_finance_type (finance_type_code,label) VALUES
 (110,'Standard grant'),(210,'Interest subsidy'),(410,'Aid loan excluding debt reorganisation'),
 (421,'Standard loan'),(422,'Reimbursable grant');

INSERT INTO ref_currency (currency_code, currency_name) VALUES ('USD','US dollar'),('GBP','Pound sterling'),('EUR','Euro'),('PKR','Pakistani rupee');
INSERT INTO ref_country  (country_code, country_name)   VALUES ('PK','Pakistan');

INSERT INTO ref_code_alias (codelist, legacy_value, canonical_value, note) VALUES
 ('transaction_type','D','3','IATI 1.x letter code: Disbursement'),
 ('transaction_type','C','2','IATI 1.x letter code: Commitment (mapped to Outgoing commitment) - ASSUMPTION, verify'),
 ('transaction_type','E','4','IATI 1.x letter code: Expenditure'),
 ('transaction_type','IF','1','IATI 1.x letter code: Incoming funds'),
 ('transaction_type','IR','5','IATI 1.x letter code: Interest repayment -> Interest payment - ASSUMPTION'),
 ('transaction_type','LR','6','IATI 1.x letter code: Loan repayment'),
 ('transaction_type','R','7','IATI 1.x letter code: Reimbursement'),
 ('activity_date_type','start-actual','2','word used instead of numeric code'),
 ('activity_date_type','end-actual','4','word used instead of numeric code'),
 ('activity_date_type','start-planned','1','word used instead of numeric code'),
 ('activity_date_type','end-planned','3','word used instead of numeric code'),
 ('organisation_role','Funding','1','word used instead of numeric code'),
 ('organisation_role','Accountable','2','word used instead of numeric code'),
 ('organisation_role','Extending','3','word used instead of numeric code'),
 ('organisation_role','Implementing','4','word used instead of numeric code'),
 ('boolean','true','1','spelled out'),('boolean','false','0','spelled out'),
 ('hierarchy','01','1','leading zero'),('hierarchy','02','2','leading zero'),
 ('hierarchy','0',NULL,'0 is not a valid hierarchy level -> NULL'),
 ('currency','USS','USD','typo - ASSUMPTION, flagged'),
 ('tied_status','C01',NULL,'aid-type code placed in tied-status field -> NULL');
