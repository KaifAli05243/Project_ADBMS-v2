# query_catalogue.md — Task 4 (Group 04, Section B — IATI Pakistan, Dataset 17)

Schema `iati_pk` · MySQL 8 · scripts `04_queries.sql`, `05_views.sql`

**Linked to Task 3:** scope flag = ETL rules R80–R84; USD-only because R30 keeps native currency (no FX); outliers = R33 (kept, measured in Q14); suspect dates = R40; coordinates = R50/R52; parent links = R85.

**Rules applied to every money query:** USD only · `is_date_suspect=0` and 2000–2025 · `is_pakistan_scope=1` · transaction types never mixed (2 commitment / 3 disbursement / 4 expenditure) · "publisher" = reporting organisation.

| # | Business question | Stakeholder | BQ | Features | Expected output shape | Rows | Seconds |
|---|---|---|---|---|---|---|---|
| Q1 | Which publishers report the most disbursed money; how concentrated? | Ministry of Economic Affairs | – | CTE, RANK, cumulative % | 15 × (rank, publisher, n_activities, usd, pct_share, cumulative_pct) | 15 | 1.34 sec |
| Q2 | How does annual disbursement change YoY? | Finance Division | – | LAG, running total, 3-yr moving avg | 26 × 6 | 26 | 1.89 sec |
| Q3 | Which projects stall >1 year between payments? | Donor M&E officer | BQ3 | LEAD, DATEDIFF | ≤20 × (id, title, status, longest_gap, n) | 20 | 1.484 sec |
| Q4 | Top-3 sectors of each top-10 publisher | Planning Commission analyst | BQ2 | 3 CTEs, ROW_NUMBER, 5-table join | ≤30 × (publisher, rank, sector, usd) | 19 | 2.063 sec |
| Q5 | How deep are programme→project trees; money in each tree? | Programme evaluator | BQ7 | **Recursive CTE** | ≤20 × (root, publisher, n_descendants, max_depth, usd) | 20 | 0.125 sec |
| Q6 | Aid by year × publisher type with sub-totals | Aid-effectiveness analyst | – | **WITH ROLLUP**, GROUPING() | detail + subtotal + grand-total rows | 48 | 1.40 sec |
| Q7 | Money by status × type, all combinations | Programme manager | BQ3 | CUBE emulation (UNION ALL) | cross-tab, long format with 'ALL' rows | 20 | 6.75 sec |
| Q8 | Who reports commitments but never disbursements? | Transparency reviewer | – | **EXCEPT / INTERSECT** | rows × (pattern, publisher) | 131 | 1.313 sec |
| Q9 | Projects that disbursed >110 % of commitment | Auditor | BQ3 | derived tables, scalar subquery | ≤25 rows | 25 | 2.156 sec |
| Q10 | Days from start to first payment per publisher | Donor country office | – | **Temporal**, conditional AVG | ≤15 × 5 | 15 | 0.766 sec |
| Q11 | Project sites by distance band from Islamabad | Regional planner | – | **Spatial** ST_Distance_Sphere | 4 rows | 4 | 1.172 sec |
| Q12 | How unequal is project size? | Portfolio manager | – | NTILE, PERCENT_RANK | 4 rows | 4 | 1.39 sec |
| Q13 | Humanitarian share per year (incl. unknown) | UN humanitarian coordinator | BQ6 | CTE, LAG on ratio | 16 × 6 | 16 | 1.453 sec |
| Q14 | Do the flagged extreme amounts (ETL rule R33) change annual totals? | Report author / analyst | – | conditional aggregate, sensitivity check | 26 × 5 | 26 | 0.500 sec |

**Views:** `v_activity_financials`, `v_publisher_year_summary`, `v_sector_spend`, `v_delivery_scorecard` (built on the denormalised `activity_financial_summary`).

## Coverage of the brief
Ranking Q1/Q4 · running total Q1/Q2 · LAG Q2/Q13 · LEAD Q3 · moving average Q2 · CTEs all · recursive CTE Q5 · joins Q1/Q4/Q6 · subqueries Q4/Q9 · set operations Q8 · ROLLUP Q6 · CUBE-equivalent Q7 · ≥2 views (4) · temporal Q10 · spatial Q11.

## Honest limitations to quote in the report
- MySQL has no `CUBE`/`GROUPING SETS`; Q7 emulates them (4 grouping combinations).
- USD-only filter drops GBP/EUR/SEK amounts (about half of all transactions) → totals are lower bounds.
- Humanitarian flag is unknown for most rows (Q13 shows the unknown share).
- Sector split uses an equal split where percentage was NULL after ETL.
- Publisher ≠ donor; pass-through funds are reported more than once.

## Evidence
Rows and Seconds were recorded from the Workbench "Action Output" panel during execution. Visual proof is saved in `screenshots/task4/qNN.png`.