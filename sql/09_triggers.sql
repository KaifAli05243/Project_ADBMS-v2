-- =====================================================================
-- 09_triggers.sql | Task 6 - Integrity, Triggers and Transactions | IATI Pakistan (iati_pk, MySQL 8)
-- Run AFTER 03_transform.sql (the ETL load must finish before triggers exist, otherwise they fire 327k times).
-- In MySQL Workbench run the WHOLE script with the lightning bolt (the DELIMITER lines are Workbench syntax).
--
-- WHAT THIS ADDS
--   TR1  business rule   : no disbursement (3) / expenditure (4) may be recorded for a CANCELLED activity (status 5)
--                          -> trg_tx_bi, trg_tx_bu  (BEFORE INSERT / UPDATE on aid_transaction, SIGNAL 45000)
--   TR2  summary upkeep  : activity_financial_summary (the Task 2 deliberate denormalisation) is kept current
--                          -> trg_tx_ai, trg_tx_au, trg_tx_ad  call sp_refresh_activity_summary()
--   TR3  audit trail     : every change of activity.status_code is logged in audit_activity_status
--                          -> trg_activity_au
--   TR4  new activity    : a zero summary row is created for every new activity -> trg_activity_ai
-- LIMITS (state them in the report)
--   * MySQL does NOT fire triggers for foreign-key CASCADE actions (deleting an activity cascades to its transactions
--     and summary row silently - consistent here, but no audit row is written for the cascaded rows).
--   * Triggers are row-level: a bulk load of N rows runs the refresh N times. For bulk loads use  SET @skip_summary_refresh = 1;
--     then reload the summary with the INSERT of 03_transform.sql STEP 5.3 (see rebuild_order note at the bottom).
-- =====================================================================
USE iati_pk;

-- ---------------------------------------------------------------------
-- 1. Audit table. NO foreign key on purpose: an audit row must outlive the activity it describes.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS audit_activity_status (
  audit_id        INT UNSIGNED     NOT NULL AUTO_INCREMENT,
  activity_id     INT UNSIGNED     NOT NULL,
  old_status_code TINYINT UNSIGNED NULL,
  new_status_code TINYINT UNSIGNED NULL,
  changed_at      TIMESTAMP        NOT NULL DEFAULT CURRENT_TIMESTAMP,
  changed_by      VARCHAR(128)     NOT NULL,
  PRIMARY KEY (audit_id),
  KEY ix_audit_activity (activity_id, changed_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

-- ---------------------------------------------------------------------
-- 2. Stored procedure: recompute ONE activity's summary row (idempotent upsert, same formulas as 03_transform.sql STEP 5.3)
--    Recompute (not +/- delta) keeps first/last date and reversals correct for INSERT, UPDATE and DELETE alike.
-- ---------------------------------------------------------------------
DELIMITER $$
DROP PROCEDURE IF EXISTS sp_refresh_activity_summary$$
CREATE PROCEDURE sp_refresh_activity_summary(IN p_activity_id INT UNSIGNED)
BEGIN
  IF COALESCE(@skip_summary_refresh, 0) = 0 THEN
    INSERT INTO activity_financial_summary
           (activity_id, n_transactions, n_usd_transactions, usd_incoming_funds, usd_commitment,
            usd_disbursement, usd_expenditure, first_tx_date, last_tx_date)
    SELECT a.activity_id, COUNT(t.tx_id), COALESCE(SUM(t.currency_code = 'USD'), 0),
           COALESCE(SUM(CASE WHEN t.currency_code = 'USD' AND t.tx_type_code = 1 THEN t.amount END), 0),
           COALESCE(SUM(CASE WHEN t.currency_code = 'USD' AND t.tx_type_code = 2 THEN t.amount END), 0),
           COALESCE(SUM(CASE WHEN t.currency_code = 'USD' AND t.tx_type_code = 3 THEN t.amount END), 0),
           COALESCE(SUM(CASE WHEN t.currency_code = 'USD' AND t.tx_type_code = 4 THEN t.amount END), 0),
           MIN(t.tx_date), MAX(t.tx_date)
    FROM activity a LEFT JOIN aid_transaction t ON t.activity_id = a.activity_id
    WHERE a.activity_id = p_activity_id
    GROUP BY a.activity_id
    ON DUPLICATE KEY UPDATE
           n_transactions     = VALUES(n_transactions),
           n_usd_transactions = VALUES(n_usd_transactions),
           usd_incoming_funds = VALUES(usd_incoming_funds),
           usd_commitment     = VALUES(usd_commitment),
           usd_disbursement   = VALUES(usd_disbursement),
           usd_expenditure    = VALUES(usd_expenditure),
           first_tx_date      = VALUES(first_tx_date),
           last_tx_date       = VALUES(last_tx_date);
  END IF;
END$$

-- ---------------------------------------------------------------------
-- 3. TR1  business rule on aid_transaction
-- ---------------------------------------------------------------------
DROP TRIGGER IF EXISTS trg_tx_bi$$
CREATE TRIGGER trg_tx_bi BEFORE INSERT ON aid_transaction FOR EACH ROW
BEGIN
  DECLARE v_status TINYINT UNSIGNED;
  IF NEW.tx_type_code IN (3, 4) THEN
    SELECT status_code INTO v_status FROM activity WHERE activity_id = NEW.activity_id;
    IF v_status = 5 THEN
      SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'TR1: a disbursement or expenditure cannot be added to a cancelled activity';
    END IF;
  END IF;
END$$

DROP TRIGGER IF EXISTS trg_tx_bu$$
CREATE TRIGGER trg_tx_bu BEFORE UPDATE ON aid_transaction FOR EACH ROW
BEGIN
  DECLARE v_status TINYINT UNSIGNED;
  IF NEW.tx_type_code IN (3, 4)
     AND (OLD.tx_type_code <> NEW.tx_type_code OR OLD.activity_id <> NEW.activity_id) THEN
    SELECT status_code INTO v_status FROM activity WHERE activity_id = NEW.activity_id;
    IF v_status = 5 THEN
      SIGNAL SQLSTATE '45000'
        SET MESSAGE_TEXT = 'TR1: a transaction cannot be changed into a disbursement/expenditure of a cancelled activity';
    END IF;
  END IF;
END$$

-- ---------------------------------------------------------------------
-- 4. TR2  keep activity_financial_summary current (one trigger per event; MySQL allows one per event unless ordered)
-- ---------------------------------------------------------------------
DROP TRIGGER IF EXISTS trg_tx_ai$$
CREATE TRIGGER trg_tx_ai AFTER INSERT ON aid_transaction FOR EACH ROW
BEGIN
  CALL sp_refresh_activity_summary(NEW.activity_id);
END$$

DROP TRIGGER IF EXISTS trg_tx_au$$
CREATE TRIGGER trg_tx_au AFTER UPDATE ON aid_transaction FOR EACH ROW
BEGIN
  CALL sp_refresh_activity_summary(NEW.activity_id);
  IF OLD.activity_id <> NEW.activity_id THEN
    CALL sp_refresh_activity_summary(OLD.activity_id);
  END IF;
END$$

DROP TRIGGER IF EXISTS trg_tx_ad$$
CREATE TRIGGER trg_tx_ad AFTER DELETE ON aid_transaction FOR EACH ROW
BEGIN
  CALL sp_refresh_activity_summary(OLD.activity_id);
END$$

-- ---------------------------------------------------------------------
-- 5. TR3 audit trail + TR4 summary row for a new activity
-- ---------------------------------------------------------------------
DROP TRIGGER IF EXISTS trg_activity_au$$
CREATE TRIGGER trg_activity_au AFTER UPDATE ON activity FOR EACH ROW
BEGIN
  IF NOT (OLD.status_code <=> NEW.status_code) THEN
    INSERT INTO audit_activity_status (activity_id, old_status_code, new_status_code, changed_by)
    VALUES (OLD.activity_id, OLD.status_code, NEW.status_code, CURRENT_USER());
  END IF;
END$$

DROP TRIGGER IF EXISTS trg_activity_ai$$
CREATE TRIGGER trg_activity_ai AFTER INSERT ON activity FOR EACH ROW
BEGIN
  INSERT IGNORE INTO activity_financial_summary (activity_id) VALUES (NEW.activity_id);
END$$
DELIMITER ;

-- ---------------------------------------------------------------------
-- 6. Evidence (screenshot both)
-- ---------------------------------------------------------------------
-- EXPECTED: 7 triggers (trg_activity_ai, trg_activity_au, trg_tx_ad, trg_tx_ai, trg_tx_au, trg_tx_bi, trg_tx_bu)
SELECT TRIGGER_NAME, EVENT_MANIPULATION AS event, ACTION_TIMING AS timing, EVENT_OBJECT_TABLE AS on_table
FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA = 'iati_pk' ORDER BY EVENT_OBJECT_TABLE, TRIGGER_NAME;

-- EXPECTED: 0 rows missing a summary row, 0 summary rows that disagree with the fact table (proves the Task 3 load AND the procedure)
SELECT (SELECT COUNT(*) FROM activity a LEFT JOIN activity_financial_summary s ON s.activity_id = a.activity_id
        WHERE s.activity_id IS NULL) AS activities_without_summary,
       (SELECT COUNT(*) FROM (
          SELECT a.activity_id, COUNT(t.tx_id) n,
                 COALESCE(SUM(CASE WHEN t.currency_code='USD' AND t.tx_type_code=3 THEN t.amount END),0) disb,
                 COALESCE(SUM(CASE WHEN t.currency_code='USD' AND t.tx_type_code=2 THEN t.amount END),0) comm
          FROM activity a LEFT JOIN aid_transaction t ON t.activity_id = a.activity_id GROUP BY a.activity_id) x
        JOIN activity_financial_summary s ON s.activity_id = x.activity_id
        WHERE s.n_transactions <> x.n OR s.usd_disbursement <> x.disb OR s.usd_commitment <> x.comm) AS summary_rows_out_of_date;

-- ---------------------------------------------------------------------
-- REBUILD NOTE (add to rebuild_order.md): ...03_transform.sql -> 03_verify.sql -> 09_triggers.sql (triggers LAST).
-- To reload data later without 327k trigger calls:
--   SET @skip_summary_refresh = 1;  (load data)  SET @skip_summary_refresh = 0;
--   then re-run the summary INSERT of 03_transform.sql STEP 5.3 after TRUNCATE-ing activity_financial_summary (DELETE FROM ...).
-- ---------------------------------------------------------------------
