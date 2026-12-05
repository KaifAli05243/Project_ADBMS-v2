-- =====================================================================
-- 04_queries.sql | Task 4 - Advanced SQL | IATI Aid Activities - Pakistan (Dataset 17)
-- Group 04, Section B | MySQL 8.0.31+ (your DDL says 8.0.46 -> INTERSECT/EXCEPT are available)
-- Written against YOUR 01_ddl.sql (schema iati_pk). No renaming needed.
-- ---------------------------------------------------------------------
-- HOW TO RUN: select ONE query (from its "-- Qn" comment to the ';') and press Ctrl+Enter.
--             Screenshot the result grid + Action Output (rows, seconds). Do not use "run all".
-- ---------------------------------------------------------------------
-- RULES USED IN EVERY MONEY QUERY (state them in the report):
--   R1  currency_code = 'USD' only          (no FX table, ETL rule: no silent conversion)
--   R2  is_date_suspect = 0 AND tx_year BETWEEN 2000 AND 2025   (drops 1919/1970 placeholders; 2026 is incomplete)
--   R3  activity.is_pakistan_scope = 1      (drops global/regional programmes with no Pakistan link)
--   R4  never mix transaction types: 2 = outgoing commitment, 3 = disbursement, 4 = expenditure
--   R6  is_amount_outlier rows (rule R33, 100 rows) are KEPT in every query; Q14 measures their effect
--   R5  "publisher" = reporting organisation. Pass-through money is reported by several publishers,
--       so totals are NOT "total aid to Pakistan" (see critical_evaluation).
-- =====================================================================
USE iati_pk;

-- Q0 sanity checks against your Task 3 results (run first; screenshot all three)
SELECT VERSION() AS mysql_version;

-- Q0a  reconciliation written by 03_transform.sql. EXPECTED: unexplained_rows = 0 on every line
SELECT source_table, final_table, raw_rows, staging_rows, final_rows, rejected_rows, merged_rows, unexplained_rows
FROM etl_row_reconciliation ORDER BY source_table;

-- Q0b  scope split. EXPECTED (transformation_rules R80-R84): country 6,890 | tx_country 1,569 | location 748 | title 160 | none 1,667 (total 11,034)
SELECT scope_basis, COUNT(*) AS n_activities FROM activity GROUP BY scope_basis ORDER BY n_activities DESC;

-- Q0c  columns the queries rely on. EXPECTED: 0 rows missing (is_amount_outlier must exist - see note in the guide)
SELECT 'is_amount_outlier present' AS check_name, COUNT(*) AS found
FROM information_schema.COLUMNS WHERE TABLE_SCHEMA='iati_pk' AND TABLE_NAME='aid_transaction' AND COLUMN_NAME='is_amount_outlier'
UNION ALL SELECT 'summary rows', COUNT(*) FROM activity_financial_summary
UNION ALL SELECT 'resolved parent links (needed by Q5)', COUNT(*) FROM activity_relation WHERE relation_type_code = 1 AND related_activity_id IS NOT NULL;

-- ---------------------------------------------------------------------
-- Q1  Which publishers report the most disbursed money, and how concentrated is it?
--     Stakeholder: Ministry of Economic Affairs (donor coordination)
--     Uses: CTE, RANK(), cumulative share (running total), 3-table join
-- ---------------------------------------------------------------------
WITH publisher_totals AS (
    SELECT o.org_id, o.canonical_name,
           COUNT(DISTINCT a.activity_id) AS n_activities,
           SUM(t.amount)                 AS disbursed_usd
    FROM aid_transaction t
    JOIN activity     a ON a.activity_id = t.activity_id
    JOIN organisation o ON o.org_id      = a.reporting_org_id
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD'
      AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
      AND a.is_pakistan_scope = 1
    GROUP BY o.org_id, o.canonical_name
)
SELECT RANK() OVER (ORDER BY disbursed_usd DESC)                      AS rnk,
       canonical_name, n_activities, ROUND(disbursed_usd, 0)          AS disbursed_usd,
       ROUND(100 * disbursed_usd / SUM(disbursed_usd) OVER (), 2)     AS pct_share,
       ROUND(100 * SUM(disbursed_usd) OVER (ORDER BY disbursed_usd DESC
                   ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
                 / SUM(disbursed_usd) OVER (), 2)                     AS cumulative_pct
FROM publisher_totals
ORDER BY rnk
LIMIT 15;

-- ---------------------------------------------------------------------
-- Q2  How does annual disbursement change year on year?
--     Stakeholder: Finance Division / budget planners
--     Uses: CTE, running total, LAG, YoY %, 3-year moving average
-- ---------------------------------------------------------------------
WITH yearly AS (
    SELECT t.tx_year AS yr, SUM(t.amount) AS disbursed_usd
    FROM aid_transaction t
    JOIN activity a ON a.activity_id = t.activity_id
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD'
      AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
      AND a.is_pakistan_scope = 1
    GROUP BY t.tx_year
)
SELECT yr,
       ROUND(disbursed_usd, 0)                                             AS disbursed_usd,
       ROUND(SUM(disbursed_usd) OVER (ORDER BY yr), 0)                     AS running_total_usd,
       ROUND(LAG(disbursed_usd) OVER (ORDER BY yr), 0)                     AS prev_year_usd,
       ROUND(100 * (disbursed_usd - LAG(disbursed_usd) OVER (ORDER BY yr))
                 / NULLIF(LAG(disbursed_usd) OVER (ORDER BY yr), 0), 1)    AS yoy_pct,
       ROUND(AVG(disbursed_usd) OVER (ORDER BY yr
             ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 0)                 AS moving_avg_3yr_usd
FROM yearly
ORDER BY yr;

-- ---------------------------------------------------------------------
-- Q3  Which projects go quiet for more than a year between payments?
--     Stakeholder: Donor M&E (monitoring & evaluation) officer
--     Uses: LEAD, DATEDIFF, CTE, join
-- ---------------------------------------------------------------------
WITH gaps AS (
    SELECT t.activity_id, t.tx_date,
           LEAD(t.tx_date) OVER (PARTITION BY t.activity_id ORDER BY t.tx_date) AS next_tx_date
    FROM aid_transaction t
    WHERE t.tx_type_code = 3 AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
)
SELECT a.iati_identifier, a.title, s.label AS status,
       MAX(DATEDIFF(g.next_tx_date, g.tx_date)) AS longest_gap_days,
       COUNT(*)                                  AS n_disbursements
FROM gaps g
JOIN activity a            ON a.activity_id = g.activity_id AND a.is_pakistan_scope = 1
JOIN ref_activity_status s ON s.status_code = a.status_code
WHERE g.next_tx_date IS NOT NULL
GROUP BY a.activity_id, a.iati_identifier, a.title, s.label
HAVING longest_gap_days > 365
ORDER BY longest_gap_days DESC
LIMIT 20;

-- ---------------------------------------------------------------------
-- Q4  What are the top-3 sectors funded by each of the 10 biggest publishers?  (BQ2)
--     Stakeholder: Planning Commission / provincial P&D analyst
--     Uses: 3 CTEs, ROW_NUMBER() PARTITION BY, window inside CTE, 5-table join
--     Sector rule: DAC 5-digit vocabulary '1' only (avoids double counting vocab 1 + 2);
--       spend = amount x percentage; NULL percentage (ETL set out-of-range values to NULL)
--       is replaced by an equal split among that activity's sectors.
-- ---------------------------------------------------------------------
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
    SELECT sector_spend.*,
           ROW_NUMBER() OVER (PARTITION BY reporting_org_id ORDER BY usd DESC) AS rn
    FROM sector_spend
)
SELECT o.canonical_name, r.rn AS sector_rank, r.sector_code,
       rs.sector_name, ROUND(r.usd, 0) AS usd
FROM ranked r
JOIN organisation o ON o.org_id = r.reporting_org_id
LEFT JOIN ref_sector rs ON rs.vocabulary_code = '1' AND rs.sector_code = r.sector_code
WHERE r.rn <= 3
ORDER BY o.canonical_name, r.rn;

-- ---------------------------------------------------------------------
-- Q5  RECURSIVE CTE: programme -> project -> sub-project trees and the money inside them  (BQ7)
--     Stakeholder: Programme evaluator at a multilateral bank (double-counting risk)
--     activity_relation type 1 = "this activity's parent is related_activity_id".
--     Only links resolved inside this file (related_activity_id NOT NULL) are followed.
--     Money comes from activity_financial_summary (all USD, all years, loaded by 03_transform.sql STEP 5.3).
--     Cycle guard: depth < 10 and the child must not already be on the path.
-- ---------------------------------------------------------------------
WITH RECURSIVE links AS (
    SELECT activity_id AS child_id, related_activity_id AS parent_id
    FROM activity_relation
    WHERE relation_type_code = 1 AND related_activity_id IS NOT NULL
      AND related_activity_id <> activity_id
),
tree AS (
    SELECT a.activity_id, a.activity_id AS root_id, 0 AS depth,
           CAST(a.activity_id AS CHAR(500)) AS path
    FROM activity a
    WHERE NOT EXISTS (SELECT 1 FROM links l WHERE l.child_id  = a.activity_id)   -- no parent = root
      AND EXISTS     (SELECT 1 FROM links l WHERE l.parent_id = a.activity_id)   -- but has children
    UNION ALL
    SELECT l.child_id, t.root_id, t.depth + 1, CONCAT(t.path, '>', l.child_id)
    FROM tree t
    JOIN links l ON l.parent_id = t.activity_id
    WHERE t.depth < 10
      AND FIND_IN_SET(l.child_id, REPLACE(t.path, '>', ',')) = 0
)
SELECT a.iati_identifier AS root_activity, o.canonical_name AS publisher,
       COUNT(*) - 1                              AS n_descendants,
       MAX(t.depth)                              AS max_depth,
       ROUND(SUM(COALESCE(f.usd_disbursement,0)), 0) AS usd_disbursed_in_tree
FROM tree t
JOIN activity     a ON a.activity_id = t.root_id
JOIN organisation o ON o.org_id      = a.reporting_org_id
LEFT JOIN activity_financial_summary f ON f.activity_id = t.activity_id
GROUP BY t.root_id, a.iati_identifier, o.canonical_name
ORDER BY n_descendants DESC
LIMIT 20;

-- ---------------------------------------------------------------------
-- Q6  ROLLUP: disbursements by year x publisher type with sub-totals and grand total
--     Stakeholder: Aid-effectiveness analyst
--     Uses: GROUP BY ... WITH ROLLUP, GROUPING(), derived table, 3-table join
-- ---------------------------------------------------------------------
SELECT CASE WHEN GROUPING(yr) = 1         THEN 'ALL YEARS' ELSE CAST(yr AS CHAR) END AS year_label,
       CASE WHEN GROUPING(org_type) = 1   THEN 'ALL TYPES' ELSE org_type END         AS publisher_type,
       ROUND(SUM(amount), 0) AS disbursed_usd,
       COUNT(*)              AS n_transactions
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

-- ---------------------------------------------------------------------
-- Q7  CUBE-style cross-tab: activity status x transaction type, every sub-total combination
--     MySQL has no CUBE / GROUPING SETS -> emulated with UNION ALL of the 4 grouping sets.
--     Stakeholder: Programme manager
-- ---------------------------------------------------------------------
WITH base AS (
    SELECT s.label AS status_label, tt.label AS type_label, t.amount
    FROM aid_transaction t
    JOIN activity a              ON a.activity_id  = t.activity_id AND a.is_pakistan_scope = 1
    JOIN ref_activity_status s   ON s.status_code  = a.status_code
    JOIN ref_transaction_type tt ON tt.tx_type_code = t.tx_type_code
    WHERE t.tx_type_code IN (2,3,4) AND t.currency_code = 'USD'
      AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
)
SELECT status_label, type_label,   ROUND(SUM(amount),0) AS usd, COUNT(*) AS n FROM base GROUP BY status_label, type_label
UNION ALL
SELECT status_label, 'ALL TYPES',  ROUND(SUM(amount),0), COUNT(*)            FROM base GROUP BY status_label
UNION ALL
SELECT 'ALL STATUSES', type_label, ROUND(SUM(amount),0), COUNT(*)            FROM base GROUP BY type_label
UNION ALL
SELECT 'ALL STATUSES', 'ALL TYPES',ROUND(SUM(amount),0), COUNT(*)            FROM base
ORDER BY status_label, type_label;

-- ---------------------------------------------------------------------
-- Q8  SET OPERATIONS: which publishers report commitments but never disbursements, and who reports both?
--     Stakeholder: Transparency / data-quality reviewer
--     Uses: EXCEPT, INTERSECT, UNION ALL, IN-subquery  (needs MySQL >= 8.0.31)
-- ---------------------------------------------------------------------
SELECT 'commitments only (no disbursement published)' AS reporting_pattern, o.canonical_name
FROM organisation o
WHERE o.org_id IN (
    SELECT a.reporting_org_id FROM activity a JOIN aid_transaction t ON t.activity_id = a.activity_id WHERE t.tx_type_code = 2
    EXCEPT
    SELECT a.reporting_org_id FROM activity a JOIN aid_transaction t ON t.activity_id = a.activity_id WHERE t.tx_type_code = 3)
UNION ALL
SELECT 'both commitments and disbursements', o.canonical_name
FROM organisation o
WHERE o.org_id IN (
    SELECT a.reporting_org_id FROM activity a JOIN aid_transaction t ON t.activity_id = a.activity_id WHERE t.tx_type_code = 2
    INTERSECT
    SELECT a.reporting_org_id FROM activity a JOIN aid_transaction t ON t.activity_id = a.activity_id WHERE t.tx_type_code = 3)
ORDER BY reporting_pattern, canonical_name;

-- ---------------------------------------------------------------------
-- Q9  SUBQUERIES: which projects disbursed >110% of what they committed?  (BQ3)
--     Stakeholder: Country programme manager / auditor
--     Uses: derived tables, scalar subquery (portfolio-wide delivery rate), multi-table join
-- ---------------------------------------------------------------------
SELECT a.iati_identifier, a.title, o.canonical_name AS publisher,
       c.committed_usd, d.disbursed_usd,
       ROUND(100 * d.disbursed_usd / c.committed_usd, 1) AS pct_of_commitment,
       (SELECT ROUND(100 * SUM(CASE WHEN t.tx_type_code = 3 THEN t.amount END)
                         / NULLIF(SUM(CASE WHEN t.tx_type_code = 2 THEN t.amount END), 0), 1)
        FROM aid_transaction t
        WHERE t.currency_code = 'USD' AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025) AS portfolio_pct
FROM activity a
JOIN organisation o ON o.org_id = a.reporting_org_id
JOIN (SELECT activity_id, SUM(amount) AS committed_usd FROM aid_transaction
      WHERE tx_type_code = 2 AND currency_code = 'USD' AND is_date_suspect = 0
      GROUP BY activity_id) c ON c.activity_id = a.activity_id
JOIN (SELECT activity_id, SUM(amount) AS disbursed_usd FROM aid_transaction
      WHERE tx_type_code = 3 AND currency_code = 'USD' AND is_date_suspect = 0
      GROUP BY activity_id) d ON d.activity_id = a.activity_id
WHERE a.is_pakistan_scope = 1 AND c.committed_usd > 0 AND d.disbursed_usd > 1.10 * c.committed_usd
ORDER BY pct_of_commitment DESC
LIMIT 25;

-- ---------------------------------------------------------------------
-- Q10  TEMPORAL: how many days pass between project start and the first disbursement?
--      Stakeholder: Donor country office (implementation speed)
--      Start = actual start (date type 2), else planned start (type 1).
--      Uses: 2 CTEs, conditional aggregate, DATEDIFF, HAVING
-- ---------------------------------------------------------------------
WITH start_dt AS (
    SELECT activity_id,
           COALESCE(MIN(CASE WHEN date_type_code = 2 THEN date_value END),
                    MIN(CASE WHEN date_type_code = 1 THEN date_value END)) AS start_date
    FROM activity_date
    WHERE date_value IS NOT NULL
    GROUP BY activity_id
),
first_disb AS (
    SELECT activity_id, MIN(tx_date) AS first_disb_date
    FROM aid_transaction
    WHERE tx_type_code = 3 AND is_date_suspect = 0
    GROUP BY activity_id
)
SELECT o.canonical_name AS publisher, COUNT(*) AS n_projects,
       ROUND(AVG(CASE WHEN DATEDIFF(f.first_disb_date, s.start_date) >= 0
                      THEN DATEDIFF(f.first_disb_date, s.start_date) END), 0) AS avg_days_to_first_payment,
       MAX(DATEDIFF(f.first_disb_date, s.start_date))                          AS max_days,
       SUM(f.first_disb_date < s.start_date)                                   AS n_paid_before_start
FROM activity a
JOIN start_dt     s ON s.activity_id = a.activity_id
JOIN first_disb   f ON f.activity_id = a.activity_id
JOIN organisation o ON o.org_id      = a.reporting_org_id
WHERE a.is_pakistan_scope = 1
GROUP BY o.org_id, o.canonical_name
HAVING COUNT(*) >= 20
ORDER BY avg_days_to_first_payment DESC
LIMIT 15;

-- ---------------------------------------------------------------------
-- Q11  SPATIAL: how many geocoded project sites lie in each distance band from Islamabad?
--      Stakeholder: Regional development planner
--      ST_Distance_Sphere(POINT(lon,lat), POINT(lon,lat)) -> metres (longitude FIRST).
--      Uses ETL flags: in_pk_bbox = 1 and is_coord_suspect = 0.
-- ---------------------------------------------------------------------
SELECT CASE WHEN km <=  50 THEN '1: 0-50 km'
            WHEN km <= 200 THEN '2: 50-200 km'
            WHEN km <= 500 THEN '3: 200-500 km'
            ELSE                '4: over 500 km' END AS distance_band,
       COUNT(*)                    AS n_locations,
       COUNT(DISTINCT activity_id) AS n_activities,
       COUNT(DISTINCT reporting_org_id) AS n_publishers
FROM (
    SELECT l.activity_id, a.reporting_org_id,
           ST_Distance_Sphere(POINT(l.longitude, l.latitude), POINT(73.0479, 33.6844)) / 1000 AS km
    FROM activity_location l
    JOIN activity a ON a.activity_id = l.activity_id
    WHERE l.in_pk_bbox = 1 AND l.is_coord_suspect = 0
) d
GROUP BY distance_band
ORDER BY distance_band;

-- ---------------------------------------------------------------------
-- Q12  NTILE / PERCENT_RANK: how unequal is project size?
--      Stakeholder: Portfolio manager (small-grant vs large-grant strategy)
-- ---------------------------------------------------------------------
WITH proj AS (
    SELECT t.activity_id, SUM(t.amount) AS disbursed_usd
    FROM aid_transaction t
    JOIN activity a ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD'
      AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
    GROUP BY t.activity_id
    HAVING SUM(t.amount) > 0
),
q AS (
    SELECT activity_id, disbursed_usd,
           NTILE(4) OVER (ORDER BY disbursed_usd)       AS size_quartile,
           PERCENT_RANK() OVER (ORDER BY disbursed_usd) AS pct_rank
    FROM proj
)
SELECT size_quartile, COUNT(*) AS n_projects,
       ROUND(MIN(disbursed_usd),0) AS min_usd, ROUND(MAX(disbursed_usd),0) AS max_usd,
       ROUND(SUM(disbursed_usd),0) AS total_usd,
       ROUND(100 * SUM(disbursed_usd) / SUM(SUM(disbursed_usd)) OVER (), 1) AS pct_of_all_money
FROM q
GROUP BY size_quartile
ORDER BY size_quartile;

-- ---------------------------------------------------------------------
-- Q13  How big is the humanitarian share of disbursements each year?  (BQ6)
--      Stakeholder: UN humanitarian coordinator / OCHA analyst
--      Flag = transaction flag, else activity flag; NULL stays "unknown" (64% of activities
--      have no flag) - the unknown share is reported, never silently counted as "development".
--      Uses: CTE, conditional SUM, window LAG on a ratio
-- ---------------------------------------------------------------------
WITH flagged AS (
    SELECT t.tx_year AS yr, t.amount,
           COALESCE(t.is_humanitarian, a.is_humanitarian) AS hum
    FROM aid_transaction t
    JOIN activity a ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
    WHERE t.tx_type_code = 3 AND t.currency_code = 'USD'
      AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2010 AND 2025
),
yearly AS (
    SELECT yr,
           SUM(CASE WHEN hum = 1    THEN amount ELSE 0 END) AS humanitarian_usd,
           SUM(CASE WHEN hum = 0    THEN amount ELSE 0 END) AS development_usd,
           SUM(CASE WHEN hum IS NULL THEN amount ELSE 0 END) AS unknown_usd
    FROM flagged GROUP BY yr
)
SELECT yr, ROUND(humanitarian_usd,0) AS humanitarian_usd, ROUND(development_usd,0) AS development_usd,
       ROUND(unknown_usd,0) AS unknown_usd,
       ROUND(100 * humanitarian_usd / NULLIF(humanitarian_usd + development_usd, 0), 1) AS hum_pct_of_flagged,
       ROUND(100 * humanitarian_usd / NULLIF(humanitarian_usd + development_usd, 0)
           - LAG(100 * humanitarian_usd / NULLIF(humanitarian_usd + development_usd, 0)) OVER (ORDER BY yr), 1) AS change_pct_points
FROM yearly
ORDER BY yr;

-- ---------------------------------------------------------------------
-- Q14  How much do the flagged extreme amounts (rule R33) change annual totals?
--      Stakeholder: Data analyst / report author (sensitivity check)
--      The ETL flags amounts far above their own currency's norm; we KEPT them (fidelity).
--      This query shows whether excluding them would change the story.
-- ---------------------------------------------------------------------
SELECT t.tx_year AS yr,
       ROUND(SUM(t.amount), 0)                                        AS all_disbursed_usd,
       ROUND(SUM(CASE WHEN t.is_amount_outlier = 0 THEN t.amount END), 0) AS without_outliers_usd,
       SUM(t.is_amount_outlier)                                       AS n_outlier_rows,
       ROUND(100 * SUM(CASE WHEN t.is_amount_outlier = 1 THEN t.amount ELSE 0 END)
                 / NULLIF(SUM(t.amount), 0), 1)                       AS pct_of_total_from_outliers
FROM aid_transaction t
JOIN activity a ON a.activity_id = t.activity_id AND a.is_pakistan_scope = 1
WHERE t.tx_type_code = 3 AND t.currency_code = 'USD'
  AND t.is_date_suspect = 0 AND t.tx_year BETWEEN 2000 AND 2025
GROUP BY t.tx_year
ORDER BY t.tx_year;
