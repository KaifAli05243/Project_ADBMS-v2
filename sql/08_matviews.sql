-- =====================================================================
-- 08_matviews.sql | Task 5 | MySQL has no MATERIALIZED VIEW -> a summary table refreshed by a stored procedure
-- mv_activity_year_usd : grain = activity x year x transaction type (2,3,4), USD only, valid dates 2000-2025, Pakistan scope.
-- It answers Q2, Q4, Q6, Q9 without scanning the 327k-row fact table.  Cost: it is a COPY (can go stale; refresh after any load).
-- Run in Workbench (the DELIMITER lines are Workbench syntax, not SQL).
-- =====================================================================
USE iati_pk;

DROP TABLE IF EXISTS mv_activity_year_usd;
CREATE TABLE mv_activity_year_usd (
  activity_id      INT UNSIGNED     NOT NULL,
  reporting_org_id INT UNSIGNED     NOT NULL,
  tx_year          SMALLINT         NOT NULL,
  tx_type_code     TINYINT UNSIGNED NOT NULL,
  usd              DECIMAL(24,2)    NOT NULL,
  n_tx             INT UNSIGNED     NOT NULL,
  PRIMARY KEY (activity_id, tx_year, tx_type_code),
  KEY ix_mv_type_year (tx_type_code, tx_year)
) ENGINE=InnoDB COMMENT='Summary table (materialised-view substitute). Refresh with CALL sp_refresh_mv_activity_year_usd()';

DELIMITER $$
DROP PROCEDURE IF EXISTS sp_refresh_mv_activity_year_usd$$
CREATE PROCEDURE sp_refresh_mv_activity_year_usd()
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION BEGIN ROLLBACK; RESIGNAL; END;
  START TRANSACTION;
  DELETE FROM mv_activity_year_usd;                 -- DELETE (not TRUNCATE) so the refresh is one atomic transaction
  INSERT INTO mv_activity_year_usd (activity_id, reporting_org_id, tx_year, tx_type_code, usd, n_tx)
  SELECT t.activity_id, a.reporting_org_id, t.tx_year, t.tx_type_code, SUM(t.amount), COUNT(*)
  FROM aid_transaction t
  JOIN activity a ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
  WHERE t.currency_code = 'USD' AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
    AND t.tx_type_code IN (2,3,4)
  GROUP BY t.activity_id, a.reporting_org_id, t.tx_year, t.tx_type_code;
  COMMIT;
END$$
DELIMITER ;

CALL sp_refresh_mv_activity_year_usd();

-- ---- evidence ----
-- E1 size of the summary vs the fact table
SELECT 'mv_activity_year_usd' AS tbl, COUNT(*) AS n_rows FROM mv_activity_year_usd
UNION ALL SELECT 'aid_transaction', COUNT(*) FROM aid_transaction;
-- E2 CORRECTNESS: the summary must reproduce the base-table answer exactly. EXPECTED: diff_usd = 0 for every type
SELECT m.tx_type_code, ROUND(m.usd,2) AS mv_usd, ROUND(b.usd,2) AS base_usd, ROUND(m.usd - b.usd, 2) AS diff_usd
FROM (SELECT tx_type_code, SUM(usd) AS usd FROM mv_activity_year_usd GROUP BY tx_type_code) m
JOIN (SELECT t.tx_type_code, SUM(t.amount) AS usd
      FROM aid_transaction t JOIN activity a ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
      WHERE t.currency_code = 'USD' AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025 AND t.tx_type_code IN (2,3,4)
      GROUP BY t.tx_type_code) b ON b.tx_type_code = m.tx_type_code
ORDER BY m.tx_type_code;
-- E3 staleness demo (shows the cost of the technique): insert nothing here, just record the refresh time
SELECT NOW() AS refreshed_at_for_the_report;
