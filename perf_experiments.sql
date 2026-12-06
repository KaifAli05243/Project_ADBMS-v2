-- =====================================================================
-- perf_experiments.sql | Task 5 - Performance Engineering | IATI Pakistan (iati_pk, MySQL 8)
-- ONE file drives every experiment. Two ways to use it:
--   (a) AUTOMATIC  : python perf_capture.py   (runs every block, measures, writes before_after_table.md)
--   (b) MANUAL     : Workbench, block by block (see run_guide_task5.md, Part B)
-- Block markers (comments, harmless in Workbench):
--   -- @@ EXP  <id> | <title>        starts an experiment group
--   -- @@ DDLX <name>                setup; errors ignored (used to reset state)
--   -- @@ DDL  <name>                setup that is TIMED and logged (index/table build cost + size)
--   -- @@ SQL  <id> | <description>  a query that is MEASURED (cost, EXPLAIN ANALYZE, 3 timed runs, rows examined)
-- Every experiment starts from the SAME baseline state: only the indexes 01_ddl.sql created (FK/PK indexes).
-- NOTE: no semicolons inside comments (the runner splits statements on semicolons).
-- =====================================================================
USE iati_pk;

-- @@ EXP P0 | Reset to baseline and build the summary table (technique: pre-aggregation / "materialised view")
-- @@ DDLX reset_indexes
DROP INDEX ix_tx_cur_type ON aid_transaction;
DROP INDEX ix_tx_year_type_cur ON aid_transaction;
DROP INDEX ix_tx_disb_cover ON aid_transaction;
DROP INDEX ix_tx_act_type_date ON aid_transaction;
DROP INDEX ix_tx_type_act_date_cov ON aid_transaction;
DROP TABLE IF EXISTS aid_transaction_part;
-- @@ DDL build_mv_activity_year_usd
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
) ENGINE=InnoDB;
INSERT INTO mv_activity_year_usd
SELECT t.activity_id, a.reporting_org_id, t.tx_year, t.tx_type_code, SUM(t.amount), COUNT(*)
FROM aid_transaction t
JOIN activity a ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
WHERE t.currency_code = 'USD' AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
  AND t.tx_type_code IN (2,3,4)
GROUP BY t.activity_id, a.reporting_org_id, t.tx_year, t.tx_type_code;
-- @@ DDL analyze_baseline
ANALYZE TABLE aid_transaction, activity, activity_sector, mv_activity_year_usd;

-- =====================================================================
-- P1 = Q2  yearly disbursement (LAG / running total / moving average)
--      techniques: single-column index (expected NOT to help), composite index, covering index, summary table
-- =====================================================================
-- @@ EXP P1 | Q2 yearly disbursement trend
-- @@ SQL P1.A | baseline (FK/PK indexes only)
WITH yearly AS (
    SELECT t.tx_year AS yr, SUM(t.amount) AS disbursed_usd
    FROM aid_transaction t
    JOIN activity a ON a.activity_id = t.activity_id
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD'
      AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
      AND a.is_pakistan_scope = 1
    GROUP BY t.tx_year
)
SELECT yr, ROUND(disbursed_usd, 0) AS disbursed_usd,
       ROUND(SUM(disbursed_usd) OVER (ORDER BY yr), 0) AS running_total_usd,
       ROUND(LAG(disbursed_usd) OVER (ORDER BY yr), 0) AS prev_year_usd,
       ROUND(100 * (disbursed_usd - LAG(disbursed_usd) OVER (ORDER BY yr))
                 / NULLIF(LAG(disbursed_usd) OVER (ORDER BY yr), 0), 1) AS yoy_pct,
       ROUND(AVG(disbursed_usd) OVER (ORDER BY yr ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 0) AS moving_avg_3yr_usd
FROM yearly
ORDER BY yr;
-- @@ DDLX P1.B_create_ix_tx_cur_type
CREATE INDEX ix_tx_cur_type ON aid_transaction (currency_code, tx_type_code);
ANALYZE TABLE aid_transaction;
-- @@ SQL P1.B | + ix_tx_cur_type (currency, type) - low selectivity, expected NOT to help (IX3 in 01_indexes_plan.md)
WITH yearly AS (
    SELECT t.tx_year AS yr, SUM(t.amount) AS disbursed_usd
    FROM aid_transaction t
    JOIN activity a ON a.activity_id = t.activity_id
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD'
      AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
      AND a.is_pakistan_scope = 1
    GROUP BY t.tx_year
)
SELECT yr, ROUND(disbursed_usd, 0) AS disbursed_usd,
       ROUND(SUM(disbursed_usd) OVER (ORDER BY yr), 0) AS running_total_usd,
       ROUND(LAG(disbursed_usd) OVER (ORDER BY yr), 0) AS prev_year_usd,
       ROUND(100 * (disbursed_usd - LAG(disbursed_usd) OVER (ORDER BY yr))
                 / NULLIF(LAG(disbursed_usd) OVER (ORDER BY yr), 0), 1) AS yoy_pct,
       ROUND(AVG(disbursed_usd) OVER (ORDER BY yr ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 0) AS moving_avg_3yr_usd
FROM yearly
ORDER BY yr;
-- @@ DDLX P1.C_swap_to_ix_tx_year_type_cur
DROP INDEX ix_tx_cur_type ON aid_transaction;
CREATE INDEX ix_tx_year_type_cur ON aid_transaction (tx_year, tx_type_code, currency_code);
ANALYZE TABLE aid_transaction;
-- @@ SQL P1.C | ix_tx_year_type_cur (year, type, currency) - planned IX2, but not covering (needs amount and activity_id)
WITH yearly AS (
    SELECT t.tx_year AS yr, SUM(t.amount) AS disbursed_usd
    FROM aid_transaction t
    JOIN activity a ON a.activity_id = t.activity_id
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD'
      AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
      AND a.is_pakistan_scope = 1
    GROUP BY t.tx_year
)
SELECT yr, ROUND(disbursed_usd, 0) AS disbursed_usd,
       ROUND(SUM(disbursed_usd) OVER (ORDER BY yr), 0) AS running_total_usd,
       ROUND(LAG(disbursed_usd) OVER (ORDER BY yr), 0) AS prev_year_usd,
       ROUND(100 * (disbursed_usd - LAG(disbursed_usd) OVER (ORDER BY yr))
                 / NULLIF(LAG(disbursed_usd) OVER (ORDER BY yr), 0), 1) AS yoy_pct,
       ROUND(AVG(disbursed_usd) OVER (ORDER BY yr ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 0) AS moving_avg_3yr_usd
FROM yearly
ORDER BY yr;
-- @@ DDL P1.D_swap_to_ix_tx_disb_cover
DROP INDEX ix_tx_year_type_cur ON aid_transaction;
CREATE INDEX ix_tx_disb_cover ON aid_transaction (tx_type_code, currency_code, is_date_suspect, tx_year, activity_id, amount);
ANALYZE TABLE aid_transaction;
-- @@ SQL P1.D | ix_tx_disb_cover (type, currency, suspect, year, activity_id, amount) - COVERING index
WITH yearly AS (
    SELECT t.tx_year AS yr, SUM(t.amount) AS disbursed_usd
    FROM aid_transaction t
    JOIN activity a ON a.activity_id = t.activity_id
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD'
      AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
      AND a.is_pakistan_scope = 1
    GROUP BY t.tx_year
)
SELECT yr, ROUND(disbursed_usd, 0) AS disbursed_usd,
       ROUND(SUM(disbursed_usd) OVER (ORDER BY yr), 0) AS running_total_usd,
       ROUND(LAG(disbursed_usd) OVER (ORDER BY yr), 0) AS prev_year_usd,
       ROUND(100 * (disbursed_usd - LAG(disbursed_usd) OVER (ORDER BY yr))
                 / NULLIF(LAG(disbursed_usd) OVER (ORDER BY yr), 0), 1) AS yoy_pct,
       ROUND(AVG(disbursed_usd) OVER (ORDER BY yr ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 0) AS moving_avg_3yr_usd
FROM yearly
ORDER BY yr;
-- @@ DDLX P1.E_drop_cover
DROP INDEX ix_tx_disb_cover ON aid_transaction;
-- @@ SQL P1.E | summary table mv_activity_year_usd (no index on the fact table)
WITH yearly AS (
    SELECT m.tx_year AS yr, SUM(m.usd) AS disbursed_usd
    FROM mv_activity_year_usd m
    WHERE m.tx_type_code = 3 AND m.tx_year BETWEEN 2000 AND 2025
    GROUP BY m.tx_year
)
SELECT yr, ROUND(disbursed_usd, 0) AS disbursed_usd,
       ROUND(SUM(disbursed_usd) OVER (ORDER BY yr), 0) AS running_total_usd,
       ROUND(LAG(disbursed_usd) OVER (ORDER BY yr), 0) AS prev_year_usd,
       ROUND(100 * (disbursed_usd - LAG(disbursed_usd) OVER (ORDER BY yr))
                 / NULLIF(LAG(disbursed_usd) OVER (ORDER BY yr), 0), 1) AS yoy_pct,
       ROUND(AVG(disbursed_usd) OVER (ORDER BY yr ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 0) AS moving_avg_3yr_usd
FROM yearly
ORDER BY yr;

-- =====================================================================
-- P2 = Q3  stalled projects (LEAD over per-activity payment dates)
--      techniques: composite index in the planned order, covering index in a better order, query rewrite
-- =====================================================================
-- @@ EXP P2 | Q3 stalled projects (LEAD)
-- @@ SQL P2.A | baseline
WITH gaps AS (
    SELECT t.activity_id, t.tx_date,
           LEAD(t.tx_date) OVER (PARTITION BY t.activity_id ORDER BY t.tx_date) AS next_tx_date
    FROM aid_transaction t
    WHERE t.tx_type_code = 3 AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
)
SELECT a.iati_identifier, a.title, s.label AS status,
       MAX(DATEDIFF(g.next_tx_date, g.tx_date)) AS longest_gap_days,
       COUNT(*) AS n_disbursements
FROM gaps g
JOIN activity a            ON a.activity_id = g.activity_id AND a.is_pakistan_scope = 1
JOIN ref_activity_status s ON s.status_code = a.status_code
WHERE g.next_tx_date IS NOT NULL
GROUP BY a.activity_id, a.iati_identifier, a.title, s.label
HAVING longest_gap_days > 365
ORDER BY longest_gap_days DESC
LIMIT 20;
-- @@ DDL P2.B_create_ix_tx_act_type_date
CREATE INDEX ix_tx_act_type_date ON aid_transaction (activity_id, tx_type_code, tx_date);
ANALYZE TABLE aid_transaction;
-- @@ SQL P2.B | + ix_tx_act_type_date (activity, type, date) - planned IX1
WITH gaps AS (
    SELECT t.activity_id, t.tx_date,
           LEAD(t.tx_date) OVER (PARTITION BY t.activity_id ORDER BY t.tx_date) AS next_tx_date
    FROM aid_transaction t
    WHERE t.tx_type_code = 3 AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
)
SELECT a.iati_identifier, a.title, s.label AS status,
       MAX(DATEDIFF(g.next_tx_date, g.tx_date)) AS longest_gap_days,
       COUNT(*) AS n_disbursements
FROM gaps g
JOIN activity a            ON a.activity_id = g.activity_id AND a.is_pakistan_scope = 1
JOIN ref_activity_status s ON s.status_code = a.status_code
WHERE g.next_tx_date IS NOT NULL
GROUP BY a.activity_id, a.iati_identifier, a.title, s.label
HAVING longest_gap_days > 365
ORDER BY longest_gap_days DESC
LIMIT 20;
-- @@ DDL P2.C_swap_to_ix_tx_type_act_date_cov
DROP INDEX ix_tx_act_type_date ON aid_transaction;
CREATE INDEX ix_tx_type_act_date_cov ON aid_transaction (tx_type_code, activity_id, tx_date, is_date_suspect, tx_year);
ANALYZE TABLE aid_transaction;
-- @@ SQL P2.C | ix_tx_type_act_date_cov (type FIRST, then activity, date) - covering and already in window order
WITH gaps AS (
    SELECT t.activity_id, t.tx_date,
           LEAD(t.tx_date) OVER (PARTITION BY t.activity_id ORDER BY t.tx_date) AS next_tx_date
    FROM aid_transaction t
    WHERE t.tx_type_code = 3 AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
)
SELECT a.iati_identifier, a.title, s.label AS status,
       MAX(DATEDIFF(g.next_tx_date, g.tx_date)) AS longest_gap_days,
       COUNT(*) AS n_disbursements
FROM gaps g
JOIN activity a            ON a.activity_id = g.activity_id AND a.is_pakistan_scope = 1
JOIN ref_activity_status s ON s.status_code = a.status_code
WHERE g.next_tx_date IS NOT NULL
GROUP BY a.activity_id, a.iati_identifier, a.title, s.label
HAVING longest_gap_days > 365
ORDER BY longest_gap_days DESC
LIMIT 20;
-- @@ SQL P2.D | rewrite: scope filter pushed INTO the window CTE (fewer rows enter LEAD) + covering index
WITH gaps AS (
    SELECT t.activity_id, t.tx_date,
           LEAD(t.tx_date) OVER (PARTITION BY t.activity_id ORDER BY t.tx_date) AS next_tx_date
    FROM aid_transaction t
    JOIN activity a0 ON a0.activity_id = t.activity_id AND a0.is_pakistan_scope = 1
    WHERE t.tx_type_code = 3 AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
)
SELECT a.iati_identifier, a.title, s.label AS status,
       MAX(DATEDIFF(g.next_tx_date, g.tx_date)) AS longest_gap_days,
       COUNT(*) AS n_disbursements
FROM gaps g
JOIN activity a            ON a.activity_id = g.activity_id
JOIN ref_activity_status s ON s.status_code = a.status_code
WHERE g.next_tx_date IS NOT NULL
GROUP BY a.activity_id, a.iati_identifier, a.title, s.label
HAVING longest_gap_days > 365
ORDER BY longest_gap_days DESC
LIMIT 20;
-- @@ DDLX P2.E_drop_index
DROP INDEX ix_tx_type_act_date_cov ON aid_transaction;
-- @@ SQL P2.E | rewrite only (scope filter inside CTE), NO new index - isolates the rewrite effect
WITH gaps AS (
    SELECT t.activity_id, t.tx_date,
           LEAD(t.tx_date) OVER (PARTITION BY t.activity_id ORDER BY t.tx_date) AS next_tx_date
    FROM aid_transaction t
    JOIN activity a0 ON a0.activity_id = t.activity_id AND a0.is_pakistan_scope = 1
    WHERE t.tx_type_code = 3 AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
)
SELECT a.iati_identifier, a.title, s.label AS status,
       MAX(DATEDIFF(g.next_tx_date, g.tx_date)) AS longest_gap_days,
       COUNT(*) AS n_disbursements
FROM gaps g
JOIN activity a            ON a.activity_id = g.activity_id
JOIN ref_activity_status s ON s.status_code = a.status_code
WHERE g.next_tx_date IS NOT NULL
GROUP BY a.activity_id, a.iati_identifier, a.title, s.label
HAVING longest_gap_days > 365
ORDER BY longest_gap_days DESC
LIMIT 20;

-- =====================================================================
-- P3 = Q4  top-3 sectors of the top-10 publishers (join fan-out is the problem)
--      techniques: covering index, query rewrite (aggregate per activity BEFORE joining sectors), summary table
-- =====================================================================
-- @@ EXP P3 | Q4 top sectors per publisher
-- @@ SQL P3.A | baseline
WITH top10 AS (
    SELECT a.reporting_org_id
    FROM aid_transaction t JOIN activity a ON a.activity_id = t.activity_id
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0
      AND t.tx_year BETWEEN 2000 AND 2025 AND a.is_pakistan_scope = 1
    GROUP BY a.reporting_org_id
    ORDER BY SUM(t.amount) DESC
    LIMIT 10
),
sector_weight AS (
    SELECT s.activity_id, s.sector_code,
           COALESCE(s.percentage, 100 / COUNT(*) OVER (PARTITION BY s.activity_id)) / 100 AS w
    FROM activity_sector s
    WHERE s.vocabulary_code = '1'
),
sector_spend AS (
    SELECT a.reporting_org_id, w.sector_code, SUM(t.amount * w.w) AS usd
    FROM aid_transaction t
    JOIN activity      a ON a.activity_id = t.activity_id
    JOIN sector_weight w ON w.activity_id = t.activity_id
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0
      AND t.tx_year BETWEEN 2000 AND 2025 AND a.is_pakistan_scope = 1
      AND a.reporting_org_id IN (SELECT reporting_org_id FROM top10)
    GROUP BY a.reporting_org_id, w.sector_code
),
ranked AS (
    SELECT sector_spend.*, ROW_NUMBER() OVER (PARTITION BY reporting_org_id ORDER BY usd DESC) AS rn
    FROM sector_spend
)
SELECT o.canonical_name, r.rn AS sector_rank, r.sector_code, rs.sector_name, ROUND(r.usd, 0) AS usd
FROM ranked r
JOIN organisation o ON o.org_id = r.reporting_org_id
LEFT JOIN ref_sector rs ON rs.vocabulary_code = '1' AND rs.sector_code = r.sector_code
WHERE r.rn <= 3
ORDER BY o.canonical_name, r.rn;
-- @@ DDL P3.B_create_ix_tx_disb_cover
CREATE INDEX ix_tx_disb_cover ON aid_transaction (tx_type_code, currency_code, is_date_suspect, tx_year, activity_id, amount);
ANALYZE TABLE aid_transaction;
-- @@ SQL P3.B | baseline query + covering index
WITH top10 AS (
    SELECT a.reporting_org_id
    FROM aid_transaction t JOIN activity a ON a.activity_id = t.activity_id
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0
      AND t.tx_year BETWEEN 2000 AND 2025 AND a.is_pakistan_scope = 1
    GROUP BY a.reporting_org_id
    ORDER BY SUM(t.amount) DESC
    LIMIT 10
),
sector_weight AS (
    SELECT s.activity_id, s.sector_code,
           COALESCE(s.percentage, 100 / COUNT(*) OVER (PARTITION BY s.activity_id)) / 100 AS w
    FROM activity_sector s
    WHERE s.vocabulary_code = '1'
),
sector_spend AS (
    SELECT a.reporting_org_id, w.sector_code, SUM(t.amount * w.w) AS usd
    FROM aid_transaction t
    JOIN activity      a ON a.activity_id = t.activity_id
    JOIN sector_weight w ON w.activity_id = t.activity_id
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0
      AND t.tx_year BETWEEN 2000 AND 2025 AND a.is_pakistan_scope = 1
      AND a.reporting_org_id IN (SELECT reporting_org_id FROM top10)
    GROUP BY a.reporting_org_id, w.sector_code
),
ranked AS (
    SELECT sector_spend.*, ROW_NUMBER() OVER (PARTITION BY reporting_org_id ORDER BY usd DESC) AS rn
    FROM sector_spend
)
SELECT o.canonical_name, r.rn AS sector_rank, r.sector_code, rs.sector_name, ROUND(r.usd, 0) AS usd
FROM ranked r
JOIN organisation o ON o.org_id = r.reporting_org_id
LEFT JOIN ref_sector rs ON rs.vocabulary_code = '1' AND rs.sector_code = r.sector_code
WHERE r.rn <= 3
ORDER BY o.canonical_name, r.rn;
-- @@ DDLX P3.C_drop_cover
DROP INDEX ix_tx_disb_cover ON aid_transaction;
-- @@ SQL P3.C | rewrite only: aggregate transactions per activity once (act_usd), then join sectors
WITH act_usd AS (
    SELECT a.activity_id, a.reporting_org_id, SUM(t.amount) AS usd
    FROM aid_transaction t
    JOIN activity a ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0
      AND t.tx_year BETWEEN 2000 AND 2025
    GROUP BY a.activity_id, a.reporting_org_id
),
top10 AS (
    SELECT reporting_org_id FROM act_usd GROUP BY reporting_org_id ORDER BY SUM(usd) DESC LIMIT 10
),
sector_weight AS (
    SELECT s.activity_id, s.sector_code,
           COALESCE(s.percentage, 100 / COUNT(*) OVER (PARTITION BY s.activity_id)) / 100 AS w
    FROM activity_sector s
    WHERE s.vocabulary_code = '1'
),
sector_spend AS (
    SELECT u.reporting_org_id, w.sector_code, SUM(u.usd * w.w) AS usd
    FROM act_usd u
    JOIN sector_weight w ON w.activity_id = u.activity_id
    WHERE u.reporting_org_id IN (SELECT reporting_org_id FROM top10)
    GROUP BY u.reporting_org_id, w.sector_code
),
ranked AS (
    SELECT sector_spend.*, ROW_NUMBER() OVER (PARTITION BY reporting_org_id ORDER BY usd DESC) AS rn
    FROM sector_spend
)
SELECT o.canonical_name, r.rn AS sector_rank, r.sector_code, rs.sector_name, ROUND(r.usd, 0) AS usd
FROM ranked r
JOIN organisation o ON o.org_id = r.reporting_org_id
LEFT JOIN ref_sector rs ON rs.vocabulary_code = '1' AND rs.sector_code = r.sector_code
WHERE r.rn <= 3
ORDER BY o.canonical_name, r.rn;
-- @@ DDL P3.D_create_ix_tx_disb_cover
CREATE INDEX ix_tx_disb_cover ON aid_transaction (tx_type_code, currency_code, is_date_suspect, tx_year, activity_id, amount);
ANALYZE TABLE aid_transaction;
-- @@ SQL P3.D | rewrite + covering index
WITH act_usd AS (
    SELECT a.activity_id, a.reporting_org_id, SUM(t.amount) AS usd
    FROM aid_transaction t
    JOIN activity a ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0
      AND t.tx_year BETWEEN 2000 AND 2025
    GROUP BY a.activity_id, a.reporting_org_id
),
top10 AS (
    SELECT reporting_org_id FROM act_usd GROUP BY reporting_org_id ORDER BY SUM(usd) DESC LIMIT 10
),
sector_weight AS (
    SELECT s.activity_id, s.sector_code,
           COALESCE(s.percentage, 100 / COUNT(*) OVER (PARTITION BY s.activity_id)) / 100 AS w
    FROM activity_sector s
    WHERE s.vocabulary_code = '1'
),
sector_spend AS (
    SELECT u.reporting_org_id, w.sector_code, SUM(u.usd * w.w) AS usd
    FROM act_usd u
    JOIN sector_weight w ON w.activity_id = u.activity_id
    WHERE u.reporting_org_id IN (SELECT reporting_org_id FROM top10)
    GROUP BY u.reporting_org_id, w.sector_code
),
ranked AS (
    SELECT sector_spend.*, ROW_NUMBER() OVER (PARTITION BY reporting_org_id ORDER BY usd DESC) AS rn
    FROM sector_spend
)
SELECT o.canonical_name, r.rn AS sector_rank, r.sector_code, rs.sector_name, ROUND(r.usd, 0) AS usd
FROM ranked r
JOIN organisation o ON o.org_id = r.reporting_org_id
LEFT JOIN ref_sector rs ON rs.vocabulary_code = '1' AND rs.sector_code = r.sector_code
WHERE r.rn <= 3
ORDER BY o.canonical_name, r.rn;
-- @@ DDLX P3.E_drop_cover
DROP INDEX ix_tx_disb_cover ON aid_transaction;
-- @@ SQL P3.E | rewrite reading the summary table (no fact-table scan at all)
WITH act_usd AS (
    SELECT m.activity_id, m.reporting_org_id, SUM(m.usd) AS usd
    FROM mv_activity_year_usd m
    WHERE m.tx_type_code = 3 AND m.tx_year BETWEEN 2000 AND 2025
    GROUP BY m.activity_id, m.reporting_org_id
),
top10 AS (
    SELECT reporting_org_id FROM act_usd GROUP BY reporting_org_id ORDER BY SUM(usd) DESC LIMIT 10
),
sector_weight AS (
    SELECT s.activity_id, s.sector_code,
           COALESCE(s.percentage, 100 / COUNT(*) OVER (PARTITION BY s.activity_id)) / 100 AS w
    FROM activity_sector s
    WHERE s.vocabulary_code = '1'
),
sector_spend AS (
    SELECT u.reporting_org_id, w.sector_code, SUM(u.usd * w.w) AS usd
    FROM act_usd u
    JOIN sector_weight w ON w.activity_id = u.activity_id
    WHERE u.reporting_org_id IN (SELECT reporting_org_id FROM top10)
    GROUP BY u.reporting_org_id, w.sector_code
),
ranked AS (
    SELECT sector_spend.*, ROW_NUMBER() OVER (PARTITION BY reporting_org_id ORDER BY usd DESC) AS rn
    FROM sector_spend
)
SELECT o.canonical_name, r.rn AS sector_rank, r.sector_code, rs.sector_name, ROUND(r.usd, 0) AS usd
FROM ranked r
JOIN organisation o ON o.org_id = r.reporting_org_id
LEFT JOIN ref_sector rs ON rs.vocabulary_code = '1' AND rs.sector_code = r.sector_code
WHERE r.rn <= 3
ORDER BY o.canonical_name, r.rn;

-- =====================================================================
-- P4 = Q9  projects that over-disbursed (the fact table is scanned 3 times in the baseline)
--      techniques: covering index, rewrite to ONE conditional-aggregation scan, summary table
-- =====================================================================
-- @@ EXP P4 | Q9 over-disbursed projects
-- @@ SQL P4.A | baseline (3 scans of aid_transaction)
SELECT a.iati_identifier, a.title, o.canonical_name AS publisher,
       c.committed_usd, d.disbursed_usd,
       ROUND(100 * d.disbursed_usd / c.committed_usd, 1) AS pct_of_commitment,
       (SELECT ROUND(100 * SUM(CASE WHEN t.tx_type_code = 3 THEN t.amount END)
                         / NULLIF(SUM(CASE WHEN t.tx_type_code = 2 THEN t.amount END), 0), 1)
        FROM aid_transaction t
        JOIN activity a2 ON a2.activity_id = t.activity_id AND a2.is_pakistan_scope = 1
        WHERE t.currency_code = 'USD' AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025) AS portfolio_pct
FROM activity a
JOIN organisation o ON o.org_id = a.reporting_org_id
JOIN (SELECT activity_id, SUM(amount) AS committed_usd FROM aid_transaction
      WHERE tx_type_code = 2 AND currency_code = 'USD' AND is_date_suspect = 0 AND tx_year BETWEEN 2000 AND 2025
      GROUP BY activity_id) c ON c.activity_id = a.activity_id
JOIN (SELECT activity_id, SUM(amount) AS disbursed_usd FROM aid_transaction
      WHERE tx_type_code = 3 AND currency_code = 'USD' AND is_date_suspect = 0 AND tx_year BETWEEN 2000 AND 2025
      GROUP BY activity_id) d ON d.activity_id = a.activity_id
WHERE a.is_pakistan_scope = 1 AND c.committed_usd > 0 AND d.disbursed_usd > 1.10 * c.committed_usd
ORDER BY pct_of_commitment DESC
LIMIT 25;
-- @@ DDL P4.B_create_ix_tx_disb_cover
CREATE INDEX ix_tx_disb_cover ON aid_transaction (tx_type_code, currency_code, is_date_suspect, tx_year, activity_id, amount);
ANALYZE TABLE aid_transaction;
-- @@ SQL P4.B | baseline query + covering index
SELECT a.iati_identifier, a.title, o.canonical_name AS publisher,
       c.committed_usd, d.disbursed_usd,
       ROUND(100 * d.disbursed_usd / c.committed_usd, 1) AS pct_of_commitment,
       (SELECT ROUND(100 * SUM(CASE WHEN t.tx_type_code = 3 THEN t.amount END)
                         / NULLIF(SUM(CASE WHEN t.tx_type_code = 2 THEN t.amount END), 0), 1)
        FROM aid_transaction t
        JOIN activity a2 ON a2.activity_id = t.activity_id AND a2.is_pakistan_scope = 1
        WHERE t.currency_code = 'USD' AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025) AS portfolio_pct
FROM activity a
JOIN organisation o ON o.org_id = a.reporting_org_id
JOIN (SELECT activity_id, SUM(amount) AS committed_usd FROM aid_transaction
      WHERE tx_type_code = 2 AND currency_code = 'USD' AND is_date_suspect = 0 AND tx_year BETWEEN 2000 AND 2025
      GROUP BY activity_id) c ON c.activity_id = a.activity_id
JOIN (SELECT activity_id, SUM(amount) AS disbursed_usd FROM aid_transaction
      WHERE tx_type_code = 3 AND currency_code = 'USD' AND is_date_suspect = 0 AND tx_year BETWEEN 2000 AND 2025
      GROUP BY activity_id) d ON d.activity_id = a.activity_id
WHERE a.is_pakistan_scope = 1 AND c.committed_usd > 0 AND d.disbursed_usd > 1.10 * c.committed_usd
ORDER BY pct_of_commitment DESC
LIMIT 25;
-- @@ DDLX P4.C_drop_cover
DROP INDEX ix_tx_disb_cover ON aid_transaction;
-- @@ SQL P4.C | rewrite only: ONE scan with conditional aggregation (CTE fin used twice)
WITH fin AS (
    SELECT t.activity_id,
           SUM(CASE WHEN t.tx_type_code = 2 THEN t.amount END) AS committed_usd,
           SUM(CASE WHEN t.tx_type_code = 3 THEN t.amount END) AS disbursed_usd
    FROM aid_transaction t
    JOIN activity a0 ON a0.activity_id = t.activity_id AND a0.is_pakistan_scope = 1
    WHERE t.tx_type_code IN (2,3) AND t.currency_code = 'USD' AND t.is_date_suspect = 0
      AND t.tx_year BETWEEN 2000 AND 2025
    GROUP BY t.activity_id
)
SELECT a.iati_identifier, a.title, o.canonical_name AS publisher,
       f.committed_usd, f.disbursed_usd,
       ROUND(100 * f.disbursed_usd / f.committed_usd, 1) AS pct_of_commitment,
       (SELECT ROUND(100 * SUM(disbursed_usd) / NULLIF(SUM(committed_usd), 0), 1) FROM fin) AS portfolio_pct
FROM fin f
JOIN activity a     ON a.activity_id = f.activity_id
JOIN organisation o ON o.org_id      = a.reporting_org_id
WHERE f.committed_usd > 0 AND f.disbursed_usd > 1.10 * f.committed_usd
ORDER BY pct_of_commitment DESC
LIMIT 25;
-- @@ DDL P4.D_create_ix_tx_disb_cover
CREATE INDEX ix_tx_disb_cover ON aid_transaction (tx_type_code, currency_code, is_date_suspect, tx_year, activity_id, amount);
ANALYZE TABLE aid_transaction;
-- @@ SQL P4.D | rewrite + covering index
WITH fin AS (
    SELECT t.activity_id,
           SUM(CASE WHEN t.tx_type_code = 2 THEN t.amount END) AS committed_usd,
           SUM(CASE WHEN t.tx_type_code = 3 THEN t.amount END) AS disbursed_usd
    FROM aid_transaction t
    JOIN activity a0 ON a0.activity_id = t.activity_id AND a0.is_pakistan_scope = 1
    WHERE t.tx_type_code IN (2,3) AND t.currency_code = 'USD' AND t.is_date_suspect = 0
      AND t.tx_year BETWEEN 2000 AND 2025
    GROUP BY t.activity_id
)
SELECT a.iati_identifier, a.title, o.canonical_name AS publisher,
       f.committed_usd, f.disbursed_usd,
       ROUND(100 * f.disbursed_usd / f.committed_usd, 1) AS pct_of_commitment,
       (SELECT ROUND(100 * SUM(disbursed_usd) / NULLIF(SUM(committed_usd), 0), 1) FROM fin) AS portfolio_pct
FROM fin f
JOIN activity a     ON a.activity_id = f.activity_id
JOIN organisation o ON o.org_id      = a.reporting_org_id
WHERE f.committed_usd > 0 AND f.disbursed_usd > 1.10 * f.committed_usd
ORDER BY pct_of_commitment DESC
LIMIT 25;
-- @@ DDLX P4.E_drop_cover
DROP INDEX ix_tx_disb_cover ON aid_transaction;
-- @@ SQL P4.E | rewrite reading the summary table mv_activity_year_usd
WITH fin AS (
    SELECT m.activity_id,
           SUM(CASE WHEN m.tx_type_code = 2 THEN m.usd END) AS committed_usd,
           SUM(CASE WHEN m.tx_type_code = 3 THEN m.usd END) AS disbursed_usd
    FROM mv_activity_year_usd m
    WHERE m.tx_type_code IN (2,3) AND m.tx_year BETWEEN 2000 AND 2025
    GROUP BY m.activity_id
)
SELECT a.iati_identifier, a.title, o.canonical_name AS publisher,
       f.committed_usd, f.disbursed_usd,
       ROUND(100 * f.disbursed_usd / f.committed_usd, 1) AS pct_of_commitment,
       (SELECT ROUND(100 * SUM(disbursed_usd) / NULLIF(SUM(committed_usd), 0), 1) FROM fin) AS portfolio_pct
FROM fin f
JOIN activity a     ON a.activity_id = f.activity_id
JOIN organisation o ON o.org_id      = a.reporting_org_id
WHERE f.committed_usd > 0 AND f.disbursed_usd > 1.10 * f.committed_usd
ORDER BY pct_of_commitment DESC
LIMIT 25;

-- =====================================================================
-- P5 = Q6  ROLLUP year x publisher type for 2020-2025 (a year-restricted query: the partitioning test)
--      techniques: covering index, RANGE partitioning (copy table without FKs), partitioning + index
-- =====================================================================
-- @@ EXP P5 | Q6 ROLLUP 2020-2025 (partition pruning test)
-- @@ SQL P5.A | baseline
SELECT CASE WHEN GROUPING(yr) = 1 THEN 'ALL YEARS' ELSE CAST(yr AS CHAR) END AS year_label,
       CASE WHEN GROUPING(org_type) = 1 THEN 'ALL TYPES' ELSE org_type END AS publisher_type,
       ROUND(SUM(amount), 0) AS disbursed_usd, COUNT(*) AS n_transactions
FROM (
    SELECT t.tx_year AS yr, COALESCE(rt.label, 'Unknown type') AS org_type, t.amount
    FROM aid_transaction t
    JOIN activity     a ON a.activity_id = t.activity_id
    JOIN organisation o ON o.org_id      = a.reporting_org_id
    LEFT JOIN ref_organisation_type rt ON rt.org_type_code = o.org_type_code
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0
      AND t.tx_year BETWEEN 2020 AND 2025 AND a.is_pakistan_scope = 1
) x
GROUP BY yr, org_type WITH ROLLUP;
-- @@ DDL P5.B_create_ix_tx_disb_cover
CREATE INDEX ix_tx_disb_cover ON aid_transaction (tx_type_code, currency_code, is_date_suspect, tx_year, activity_id, amount);
ANALYZE TABLE aid_transaction;
-- @@ SQL P5.B | + covering index
SELECT CASE WHEN GROUPING(yr) = 1 THEN 'ALL YEARS' ELSE CAST(yr AS CHAR) END AS year_label,
       CASE WHEN GROUPING(org_type) = 1 THEN 'ALL TYPES' ELSE org_type END AS publisher_type,
       ROUND(SUM(amount), 0) AS disbursed_usd, COUNT(*) AS n_transactions
FROM (
    SELECT t.tx_year AS yr, COALESCE(rt.label, 'Unknown type') AS org_type, t.amount
    FROM aid_transaction t
    JOIN activity     a ON a.activity_id = t.activity_id
    JOIN organisation o ON o.org_id      = a.reporting_org_id
    LEFT JOIN ref_organisation_type rt ON rt.org_type_code = o.org_type_code
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0
      AND t.tx_year BETWEEN 2020 AND 2025 AND a.is_pakistan_scope = 1
) x
GROUP BY yr, org_type WITH ROLLUP;
-- @@ DDLX P5.C_drop_cover
DROP INDEX ix_tx_disb_cover ON aid_transaction;
-- @@ DDL P5.C_build_partitioned_copy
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
-- @@ SQL P5.C | partitioned copy (RANGE tx_year, no FKs), same query - look for 'partitions' in the plan JSON
SELECT CASE WHEN GROUPING(yr) = 1 THEN 'ALL YEARS' ELSE CAST(yr AS CHAR) END AS year_label,
       CASE WHEN GROUPING(org_type) = 1 THEN 'ALL TYPES' ELSE org_type END AS publisher_type,
       ROUND(SUM(amount), 0) AS disbursed_usd, COUNT(*) AS n_transactions
FROM (
    SELECT t.tx_year AS yr, COALESCE(rt.label, 'Unknown type') AS org_type, t.amount
    FROM aid_transaction_part t
    JOIN activity     a ON a.activity_id = t.activity_id
    JOIN organisation o ON o.org_id      = a.reporting_org_id
    LEFT JOIN ref_organisation_type rt ON rt.org_type_code = o.org_type_code
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0
      AND t.tx_year BETWEEN 2020 AND 2025 AND a.is_pakistan_scope = 1
) x
GROUP BY yr, org_type WITH ROLLUP;
-- @@ DDL P5.D_index_on_partitioned_copy
CREATE INDEX ix_part_disb_cover ON aid_transaction_part (tx_type_code, currency_code, is_date_suspect, tx_year, activity_id, amount);
ANALYZE TABLE aid_transaction_part;
-- @@ SQL P5.D | partitioned copy + covering index
SELECT CASE WHEN GROUPING(yr) = 1 THEN 'ALL YEARS' ELSE CAST(yr AS CHAR) END AS year_label,
       CASE WHEN GROUPING(org_type) = 1 THEN 'ALL TYPES' ELSE org_type END AS publisher_type,
       ROUND(SUM(amount), 0) AS disbursed_usd, COUNT(*) AS n_transactions
FROM (
    SELECT t.tx_year AS yr, COALESCE(rt.label, 'Unknown type') AS org_type, t.amount
    FROM aid_transaction_part t
    JOIN activity     a ON a.activity_id = t.activity_id
    JOIN organisation o ON o.org_id      = a.reporting_org_id
    LEFT JOIN ref_organisation_type rt ON rt.org_type_code = o.org_type_code
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0
      AND t.tx_year BETWEEN 2020 AND 2025 AND a.is_pakistan_scope = 1
) x
GROUP BY yr, org_type WITH ROLLUP;
-- @@ SQL P5.E | summary table mv_activity_year_usd (n_tx summed instead of COUNT)
SELECT CASE WHEN GROUPING(yr) = 1 THEN 'ALL YEARS' ELSE CAST(yr AS CHAR) END AS year_label,
       CASE WHEN GROUPING(org_type) = 1 THEN 'ALL TYPES' ELSE org_type END AS publisher_type,
       ROUND(SUM(amount), 0) AS disbursed_usd, SUM(n) AS n_transactions
FROM (
    SELECT m.tx_year AS yr, COALESCE(rt.label, 'Unknown type') AS org_type, m.usd AS amount, m.n_tx AS n
    FROM mv_activity_year_usd m
    JOIN organisation o ON o.org_id = m.reporting_org_id
    LEFT JOIN ref_organisation_type rt ON rt.org_type_code = o.org_type_code
    WHERE m.tx_type_code = 3 AND m.tx_year BETWEEN 2020 AND 2025
) x
GROUP BY yr, org_type WITH ROLLUP;

-- =====================================================================
-- Z  cleanup: remove experimental indexes and the partition copy. Keep mv_activity_year_usd.
--    Afterwards create ONLY the winners with 06_indexes.sql
-- =====================================================================
-- @@ EXP Z | Cleanup
-- @@ DDLX cleanup
DROP INDEX ix_tx_cur_type ON aid_transaction;
DROP INDEX ix_tx_year_type_cur ON aid_transaction;
DROP INDEX ix_tx_disb_cover ON aid_transaction;
DROP INDEX ix_tx_act_type_date ON aid_transaction;
DROP INDEX ix_tx_type_act_date_cov ON aid_transaction;
DROP TABLE IF EXISTS aid_transaction_part;