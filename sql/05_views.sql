-- =====================================================================
-- 05_views.sql | Task 4 | IATI Pakistan | MySQL 8 | run with the whole-script button (no errors expected)
-- =====================================================================
USE iati_pk;

-- V1 one row per in-scope activity: committed / disbursed / expended USD from the base fact table
CREATE OR REPLACE VIEW v_activity_financials AS
SELECT f.*,
       ROUND(100 * f.disbursed_usd / NULLIF(f.committed_usd, 0), 1) AS delivery_pct
FROM (
    SELECT a.activity_id, a.iati_identifier, a.title, a.reporting_org_id, a.status_code,
           COALESCE(SUM(CASE WHEN t.tx_type_code = 2 THEN t.amount END), 0) AS committed_usd,
           COALESCE(SUM(CASE WHEN t.tx_type_code = 3 THEN t.amount END), 0) AS disbursed_usd,
           COALESCE(SUM(CASE WHEN t.tx_type_code = 4 THEN t.amount END), 0) AS expended_usd
    FROM activity a
    LEFT JOIN aid_transaction t
           ON t.activity_id = a.activity_id AND t.currency_code = 'USD'
          AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
    WHERE a.is_pakistan_scope = 1
    GROUP BY a.activity_id, a.iati_identifier, a.title, a.reporting_org_id, a.status_code
) f;

-- V2 publisher x year disbursement summary (feeds Task 7 charts)
CREATE OR REPLACE VIEW v_publisher_year_summary AS
SELECT o.org_id, o.canonical_name, COALESCE(rt.label,'Unknown type') AS publisher_type,
       t.tx_year AS yr,
       COUNT(DISTINCT a.activity_id) AS n_active_projects,
       COUNT(*)                      AS n_transactions,
       ROUND(SUM(t.amount), 0)       AS disbursed_usd
FROM aid_transaction t
JOIN activity     a ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
JOIN organisation o ON o.org_id      = a.reporting_org_id
LEFT JOIN ref_organisation_type rt ON rt.org_type_code = o.org_type_code
WHERE t.tx_type_code = 3 AND t.currency_code = 'USD'
  AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
GROUP BY o.org_id, o.canonical_name, rt.label, t.tx_year;

-- V3 sector spend per year (DAC 5-digit vocabulary, percentage split applied)
CREATE OR REPLACE VIEW v_sector_spend AS
SELECT s.sector_code, rs.sector_name, t.tx_year AS yr,
       ROUND(SUM(t.amount * COALESCE(s.percentage, 100) / 100), 0) AS disbursed_usd
FROM aid_transaction t
JOIN activity a        ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
JOIN activity_sector s ON s.activity_id = t.activity_id AND s.vocabulary_code = '1'
LEFT JOIN ref_sector rs ON rs.vocabulary_code = s.vocabulary_code AND rs.sector_code = s.sector_code
WHERE t.tx_type_code = 3 AND t.currency_code = 'USD'
  AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
GROUP BY s.sector_code, rs.sector_name, t.tx_year;

-- V4 delivery scorecard from the DENORMALISED summary table (Task 2 DN1): fast, no scan of 330k rows
CREATE OR REPLACE VIEW v_delivery_scorecard AS
SELECT o.canonical_name AS publisher, st.label AS activity_status,
       COUNT(*)                          AS n_activities,
       ROUND(SUM(f.usd_commitment), 0)   AS committed_usd,
       ROUND(SUM(f.usd_disbursement), 0) AS disbursed_usd,
       ROUND(100 * SUM(f.usd_disbursement) / NULLIF(SUM(f.usd_commitment), 0), 1) AS delivery_pct
FROM activity_financial_summary f
JOIN activity a            ON a.activity_id = f.activity_id AND a.is_pakistan_scope = 1
JOIN organisation o        ON o.org_id      = a.reporting_org_id
JOIN ref_activity_status st ON st.status_code = a.status_code
GROUP BY o.org_id, o.canonical_name, st.status_code, st.label;

-- ---- demonstration queries (run one at a time, screenshot) ----
SHOW FULL TABLES IN iati_pk WHERE Table_type = 'VIEW';
SELECT * FROM v_activity_financials WHERE committed_usd > 0 ORDER BY delivery_pct DESC LIMIT 10;
SELECT canonical_name, yr, disbursed_usd FROM v_publisher_year_summary WHERE yr = 2024 ORDER BY disbursed_usd DESC LIMIT 10;
SELECT sector_name, SUM(disbursed_usd) AS total_usd FROM v_sector_spend GROUP BY sector_code, sector_name ORDER BY total_usd DESC LIMIT 10;
SELECT * FROM v_delivery_scorecard WHERE committed_usd > 0 ORDER BY committed_usd DESC LIMIT 15;
