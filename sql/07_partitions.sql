-- =====================================================================
-- 07_partitions.sql | Task 5 | RANGE partitioning test on a COPY of the fact table
-- WHY A COPY: in MySQL (a) partitioned InnoDB tables cannot have foreign keys, and (b) the partition column must be part of
-- every PRIMARY/UNIQUE key. Partitioning aid_transaction itself would drop its 9 FKs = integrity traded for speed.
-- The production table keeps its FKs; this copy only measures the speed side of the trade-off.
-- tx_year is a plain SMALLINT here (filled from the generated column) to avoid partitioning on a generated column.
-- Same statements as block P5.C in perf_experiments.sql.
-- =====================================================================
USE iati_pk;
DROP TABLE IF EXISTS aid_transaction_part;
CREATE TABLE aid_transaction_part (
  tx_id INT UNSIGNED NOT NULL AUTO_INCREMENT,
  activity_id INT UNSIGNED NOT NULL,
  tx_ref VARCHAR(255) NULL,
  tx_type_code TINYINT UNSIGNED NOT NULL,
  tx_date DATE NOT NULL,
  amount DECIMAL(20,2) NOT NULL,
  currency_code CHAR(3) NOT NULL,
  currency_inherited TINYINT(1) NOT NULL DEFAULT 0,
  value_date DATE NULL,
  provider_org_id INT UNSIGNED NULL,
  receiver_org_id INT UNSIGNED NULL,
  provider_activity_ref VARCHAR(100) NULL,
  receiver_activity_ref VARCHAR(160) NULL,
  description TEXT NULL,
  aid_type_code VARCHAR(10) NULL,
  finance_type_code SMALLINT UNSIGNED NULL,
  flow_type_code SMALLINT UNSIGNED NULL,
  tied_status_code TINYINT UNSIGNED NULL,
  disbursement_channel_code TINYINT UNSIGNED NULL,
  sector_code VARCHAR(100) NULL,
  recipient_country_code CHAR(2) NULL,
  is_humanitarian TINYINT(1) NULL,
  is_date_suspect TINYINT(1) NOT NULL DEFAULT 0,
  is_amount_outlier TINYINT(1) NOT NULL DEFAULT 0,
  tx_year SMALLINT NOT NULL,
  PRIMARY KEY (tx_id, tx_year),
  KEY ix_part_activity (activity_id),
  KEY ix_part_type (tx_type_code)
) ENGINE=InnoDB
PARTITION BY RANGE (tx_year) (
  PARTITION p_lt2015 VALUES LESS THAN (2015), PARTITION p2015 VALUES LESS THAN (2016),
  PARTITION p2016 VALUES LESS THAN (2017), PARTITION p2017 VALUES LESS THAN (2018),
  PARTITION p2018 VALUES LESS THAN (2019), PARTITION p2019 VALUES LESS THAN (2020),
  PARTITION p2020 VALUES LESS THAN (2021), PARTITION p2021 VALUES LESS THAN (2022),
  PARTITION p2022 VALUES LESS THAN (2023), PARTITION p2023 VALUES LESS THAN (2024),
  PARTITION p2024 VALUES LESS THAN (2025), PARTITION p2025 VALUES LESS THAN (2026),
  PARTITION p2026 VALUES LESS THAN (2027), PARTITION p_max VALUES LESS THAN MAXVALUE
);

INSERT INTO aid_transaction_part (tx_id, activity_id, tx_ref, tx_type_code, tx_date, amount, currency_code, currency_inherited,
  value_date, provider_org_id, receiver_org_id, provider_activity_ref, receiver_activity_ref, description, aid_type_code,
  finance_type_code, flow_type_code, tied_status_code, disbursement_channel_code, sector_code, recipient_country_code,
  is_humanitarian, is_date_suspect, is_amount_outlier, tx_year)
SELECT tx_id, activity_id, tx_ref, tx_type_code, tx_date, amount, currency_code, currency_inherited,
  value_date, provider_org_id, receiver_org_id, provider_activity_ref, receiver_activity_ref, description, aid_type_code,
  finance_type_code, flow_type_code, tied_status_code, disbursement_channel_code, sector_code, recipient_country_code,
  is_humanitarian, is_date_suspect, is_amount_outlier, tx_year
FROM aid_transaction;
ANALYZE TABLE aid_transaction_part;

-- ---- evidence (screenshot each) ----
-- E1 reconciliation: both counts must be equal
SELECT (SELECT COUNT(*) FROM aid_transaction) AS original_rows, (SELECT COUNT(*) FROM aid_transaction_part) AS partition_copy_rows;
-- E2 rows per partition
SELECT PARTITION_NAME, TABLE_ROWS FROM information_schema.PARTITIONS
WHERE TABLE_SCHEMA = 'iati_pk' AND TABLE_NAME = 'aid_transaction_part' ORDER BY PARTITION_ORDINAL_POSITION;
-- E3 PARTITION PRUNING: the 'partitions' column must list only p2020..p2025 (not all 14)
EXPLAIN SELECT SUM(amount) FROM aid_transaction_part WHERE tx_year BETWEEN 2020 AND 2025 AND tx_type_code = 3;
-- E4 same query without a year filter: ALL partitions are listed (pruning impossible)
EXPLAIN SELECT SUM(amount) FROM aid_transaction_part WHERE tx_type_code = 3;
-- E5 the integrity cost: foreign keys on the production table vs the copy. EXPECTED: original has FKs, the copy has 0
SELECT TABLE_NAME, COUNT(*) AS n_foreign_keys FROM information_schema.TABLE_CONSTRAINTS
WHERE TABLE_SCHEMA = 'iati_pk' AND CONSTRAINT_TYPE = 'FOREIGN KEY' AND TABLE_NAME IN ('aid_transaction','aid_transaction_part') GROUP BY TABLE_NAME;

-- Cleanup when finished (the copy doubles the storage of the fact table):
-- DROP TABLE aid_transaction_part;
