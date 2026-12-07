-- =====================================================================
-- 11_eda_queries.sql | Task 7 - EDA and Visualisation | IATI Pakistan (iati_pk, MySQL 8)
-- One result set per chart. charts.py runs every block marked  -- @@ Cn | file_name  and plots it.
-- You can also run each block by hand in Workbench (Ctrl+Enter) and export the grid as CSV (Export button) to eda_out/Cn.csv.
-- Rules (same as Task 4): USD only, is_date_suspect = 0, valid years, is_pakistan_scope = 1 for money charts.
-- No semicolons inside comments (the runner splits on semicolons).
-- =====================================================================
USE iati_pk;

-- @@ C1 | time_annual_disbursement
-- Q: has annual disbursement to Pakistan grown, and is the trend steady? (time chart)
WITH yearly AS (
    SELECT t.tx_year AS yr, SUM(t.amount) AS usd
    FROM aid_transaction t
    JOIN activity a ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0
      AND t.tx_year BETWEEN 2005 AND 2025
    GROUP BY t.tx_year
)
SELECT yr, ROUND(usd / 1e6, 2) AS disbursed_usd_m,
       ROUND(AVG(usd) OVER (ORDER BY yr ROWS BETWEEN 2 PRECEDING AND CURRENT ROW) / 1e6, 2) AS moving_avg_3yr_usd_m
FROM yearly ORDER BY yr;

-- @@ C2 | publishers_top10
-- Q: who reports most of the money, and how concentrated is it?
SELECT o.canonical_name AS publisher,
       ROUND(SUM(t.amount) / 1e6, 1) AS disbursed_usd_m,
       ROUND(100 * SUM(t.amount) / SUM(SUM(t.amount)) OVER (), 1) AS pct_share
FROM aid_transaction t
JOIN activity a     ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
JOIN organisation o ON o.org_id      = a.reporting_org_id
WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
GROUP BY o.org_id, o.canonical_name
ORDER BY SUM(t.amount) DESC
LIMIT 10;

-- @@ C3 | sectors_top10
-- Q: which sectors receive the most disbursed money? (DAC 5-digit vocabulary, percentage split applied)
SELECT COALESCE(rs.sector_name, CONCAT('Sector ', s.sector_code)) AS sector,
       ROUND(SUM(t.amount * COALESCE(s.percentage, 100) / 100) / 1e6, 1) AS disbursed_usd_m
FROM aid_transaction t
JOIN activity a        ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
JOIN activity_sector s ON s.activity_id = t.activity_id AND s.vocabulary_code = '1'
LEFT JOIN ref_sector rs ON rs.vocabulary_code = s.vocabulary_code AND rs.sector_code = s.sector_code
WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
GROUP BY s.sector_code, rs.sector_name
ORDER BY SUM(t.amount * COALESCE(s.percentage, 100) / 100) DESC
LIMIT 10;

-- @@ C4 | delivery_rate_distribution
-- Q: how much of the committed money do projects actually disburse? (distribution, 10-point bins, capped at 200 percent)
SELECT FLOOR(LEAST(s.delivery_rate, 2.0) * 10) * 10 AS bin_start_pct, COUNT(*) AS n_activities
FROM activity_financial_summary s
JOIN activity a ON a.activity_id = s.activity_id AND a.is_pakistan_scope = 1
WHERE s.usd_commitment > 0
GROUP BY FLOOR(LEAST(s.delivery_rate, 2.0) * 10) * 10
ORDER BY bin_start_pct;

-- @@ C5 | data_quality_flags
-- Q: how complete and reliable is the source data? (data-quality chart)
SELECT 'Transactions' AS scope, 'Currency blank in source (inherited)' AS issue,
       SUM(currency_inherited) AS n_flagged, COUNT(*) AS n_total, ROUND(100 * SUM(currency_inherited) / COUNT(*), 1) AS pct
FROM aid_transaction
UNION ALL SELECT 'Transactions', 'No provider organisation', SUM(provider_org_id IS NULL), COUNT(*), ROUND(100 * SUM(provider_org_id IS NULL) / COUNT(*), 1) FROM aid_transaction
UNION ALL SELECT 'Transactions', 'No receiver organisation', SUM(receiver_org_id IS NULL), COUNT(*), ROUND(100 * SUM(receiver_org_id IS NULL) / COUNT(*), 1) FROM aid_transaction
UNION ALL SELECT 'Transactions', 'Humanitarian flag unknown', SUM(is_humanitarian IS NULL), COUNT(*), ROUND(100 * SUM(is_humanitarian IS NULL) / COUNT(*), 1) FROM aid_transaction
UNION ALL SELECT 'Transactions', 'Suspect date (before 1990 or after file date)', SUM(is_date_suspect), COUNT(*), ROUND(100 * SUM(is_date_suspect) / COUNT(*), 1) FROM aid_transaction
UNION ALL SELECT 'Activities', 'No transactions at all', SUM(n_transactions = 0), COUNT(*), ROUND(100 * SUM(n_transactions = 0) / COUNT(*), 1) FROM activity_financial_summary
UNION ALL SELECT 'Activities', 'No evidence of Pakistan (out of scope)', SUM(is_pakistan_scope = 0), COUNT(*), ROUND(100 * SUM(is_pakistan_scope = 0) / COUNT(*), 1) FROM activity
UNION ALL SELECT 'Activities', 'No last-updated timestamp', SUM(last_updated_at IS NULL), COUNT(*), ROUND(100 * SUM(last_updated_at IS NULL) / COUNT(*), 1) FROM activity
UNION ALL SELECT 'Locations', 'No usable coordinates', SUM(latitude IS NULL), COUNT(*), ROUND(100 * SUM(latitude IS NULL) / COUNT(*), 1) FROM activity_location
UNION ALL SELECT 'Locations', 'Coordinates outside Pakistan box', SUM(latitude IS NOT NULL AND in_pk_bbox = 0), SUM(latitude IS NOT NULL), ROUND(100 * SUM(latitude IS NOT NULL AND in_pk_bbox = 0) / NULLIF(SUM(latitude IS NOT NULL), 0), 1) FROM activity_location;

-- @@ C6 | geographic_project_sites
-- Q: where in Pakistan are geocoded project sites? (geographic chart)
SELECT l.latitude, l.longitude, COALESCE(rt.label, 'Unknown type') AS publisher_type
FROM activity_location l
JOIN activity a     ON a.activity_id = l.activity_id
JOIN organisation o ON o.org_id      = a.reporting_org_id
LEFT JOIN ref_organisation_type rt ON rt.org_type_code = o.org_type_code
WHERE l.in_pk_bbox = 1 AND l.is_coord_suspect = 0;

-- @@ C7 | currency_mix
-- Q: why can money not simply be added up? How many currencies are in the data?
WITH c AS (SELECT currency_code, COUNT(*) AS n FROM aid_transaction GROUP BY currency_code),
     r AS (SELECT currency_code, n, ROW_NUMBER() OVER (ORDER BY n DESC) AS rk FROM c)
SELECT CASE WHEN rk <= 7 THEN currency_code ELSE 'Other' END AS currency,
       SUM(n) AS n_transactions,
       ROUND(100 * SUM(n) / (SELECT SUM(n) FROM c), 1) AS pct_of_transactions
FROM r
GROUP BY CASE WHEN rk <= 7 THEN currency_code ELSE 'Other' END
ORDER BY n_transactions DESC;

-- @@ C8 | status_commit_disburse_expend
-- Q: do closed projects deliver what they promised? Commitment vs disbursement vs expenditure by activity status
SELECT st.label AS activity_status,
       ROUND(SUM(f.usd_commitment) / 1e6, 1)   AS committed_usd_m,
       ROUND(SUM(f.usd_disbursement) / 1e6, 1) AS disbursed_usd_m,
       ROUND(SUM(f.usd_expenditure) / 1e6, 1)  AS expended_usd_m
FROM activity_financial_summary f
JOIN activity a             ON a.activity_id = f.activity_id AND a.is_pakistan_scope = 1
JOIN ref_activity_status st ON st.status_code = a.status_code
GROUP BY st.status_code, st.label
ORDER BY st.status_code;

-- @@ C9 | humanitarian_share_by_year
-- Q: how large is humanitarian aid relative to development aid, and how much is simply unclassified? (time chart)
WITH flagged AS (
    SELECT t.tx_year AS yr, t.amount, COALESCE(t.is_humanitarian, a.is_humanitarian) AS hum
    FROM aid_transaction t
    JOIN activity a ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2010 AND 2025
)
SELECT yr,
       ROUND(SUM(CASE WHEN hum = 1 THEN amount ELSE 0 END) / 1e6, 2)      AS humanitarian_usd_m,
       ROUND(SUM(CASE WHEN hum = 0 THEN amount ELSE 0 END) / 1e6, 2)      AS development_usd_m,
       ROUND(SUM(CASE WHEN hum IS NULL THEN amount ELSE 0 END) / 1e6, 2)  AS unknown_usd_m
FROM flagged GROUP BY yr ORDER BY yr;

-- @@ C10 | heatmap_publisher_year
-- Q: which publishers are active in which years? (top 10 publishers by total, 2018-2025)
SELECT o.canonical_name AS publisher, t.tx_year AS yr, ROUND(SUM(t.amount) / 1e6, 2) AS disbursed_usd_m
FROM aid_transaction t
JOIN activity a     ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
JOIN organisation o ON o.org_id      = a.reporting_org_id
WHERE t.tx_type_code = 3 AND t.currency_code = 'USD' AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2018 AND 2025
  AND a.reporting_org_id IN (
        SELECT reporting_org_id FROM (
            SELECT a2.reporting_org_id
            FROM aid_transaction t2 JOIN activity a2 ON a2.activity_id = t2.activity_id AND a2.is_pakistan_scope = 1
            WHERE t2.tx_type_code = 3 AND t2.currency_code = 'USD' AND t2.is_date_suspect = 0 AND t2.tx_year BETWEEN 2000 AND 2025
            GROUP BY a2.reporting_org_id ORDER BY SUM(t2.amount) DESC LIMIT 10) top10)
GROUP BY o.org_id, o.canonical_name, t.tx_year
ORDER BY o.canonical_name, t.tx_year;
