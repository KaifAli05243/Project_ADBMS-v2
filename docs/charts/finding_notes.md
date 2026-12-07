# charts/finding_notes.md — Task 7 (Group 04, Section B — IATI Pakistan, Dataset 17)

> HOW TO FINISH THIS FILE: run `charts.py`, look at each PNG, open `eda_out/chart_stats.md` (real numbers), then replace every ⚠️ **Finding** with 1–2 plain sentences a non-technical reader can follow: say what the chart shows, give one number, say what it means. Do not copy my "what to look for" text. Keep the hypothesis as written even if the data refuted it, and say so in the finding.
> Common filters (state once in the report): USD only · valid transaction dates (1990 → file date, years 2000–2025 unless stated) · Pakistan-scope activities · disbursements = transaction type 3 unless stated.

| # | File | Kind | SQL block |
|---|---|---|---|
| C1 | `C1_time_annual_disbursement.png` | **time** | `11_eda_queries.sql` @@ C1 |
| C2 | `C2_publishers_top10.png` | ranking | @@ C2 |
| C3 | `C3_sectors_top10.png` | ranking | @@ C3 |
| C4 | `C4_delivery_rate_distribution.png` | distribution | @@ C4 |
| C5 | `C5_data_quality_flags.png` | **data quality** | @@ C5 |
| C6 | `C6_geographic_project_sites.png` | **geographic** | @@ C6 |
| C7 | `C7_currency_mix.png` | **data quality / coverage** | @@ C7 |
| C8 | `C8_status_commit_disburse_expend.png` | comparison | @@ C8 |
| C9 | `C9_humanitarian_share_by_year.png` | **time**, composition | @@ C9 |
| C10 | `C10_heatmap_publisher_year.png` | two-way pattern | @@ C10 |

---
## C1 — Annual disbursement trend (time)
- **Question / hypothesis:** Has annual disbursement to Pakistan risen over time? *Hypothesis: yes, with a spike around the 2022 floods.*
- **Chart type & why:** Line chart — one continuous measure over ordered years; the dashed 3-year moving average separates trend from yearly noise.
- **Axes:** x = year of transaction (calendar year); y = disbursed amount, million USD.
- **Caveat:** recent years may be under-reported (late publishing); USD rows only. *(Note: The 2025 figure is likely incomplete as the data was extracted before the year ended).*
- **Finding:** The data refutes the hypothesis: disbursements peaked long before the 2022 floods, reaching a high of $6.0 billion in 2013. While there is a recent upward trend to $5.5 billion in 2025, funding has fluctuated significantly over the last two decades.

## C2 — Top 10 publishers
- **Question / hypothesis:** Who reports most of the money? *Hypothesis: a few large publishers account for most of it.*
- **Chart type & why:** Horizontal bar — long organisation names read better sideways; bars compare magnitudes; label shows share %.
- **Axes:** x = disbursed 2000–2025, million USD; y = publisher (reporting organisation).
- **Caveat:** a publisher is not always the original donor; money passed through funds is reported more than once (double counting).
- **Finding:** The hypothesis is strongly confirmed: just three publishers account for 69.3% of all reported funds, with the Asian Development Bank alone contributing 28%. The top 10 publishers combined account for an overwhelming 96.6% of the money.

## C3 — Top 10 sectors
- **Question / hypothesis:** Which sectors get the most money? *Hypothesis: health and humanitarian/emergency sectors lead.*
- **Chart type & why:** Horizontal bar — ranked categories with long labels.
- **Axes:** x = disbursed, million USD (percentage-split per activity); y = DAC sector.
- **Caveat:** activities with several sectors are split by reported percentages; missing percentages were treated as 100 %.
- **Finding:** The hypothesis is refuted; the largest sector by far is Social protection and welfare services policy, receiving $3.9 billion. Health and emergency sectors do not dominate the top spot, indicating a stronger focus on long-term social welfare.

## C4 — Delivery rate distribution
- **Question / hypothesis:** Do projects disburse what they commit? *Hypothesis: most cluster around 100 % with a long tail of under-delivery.*
- **Chart type & why:** Histogram (bars of 10-point bins) — shows the shape of one continuous measure; green marks "about on plan".
- **Axes:** x = disbursed as % of committed (10-point bins, 200+ pooled); y = number of activities.
- **Caveat:** commitments and disbursements may be reported in different years or by different publishers; activities over 200 % are pooled.
- **Finding:** The hypothesis is only partially correct: while 36% of projects delivered close to their commitments (90–110%), a massive 46% of projects delivered less than 10% of what they promised, revealing a severe problem with under-delivery.

## C5 — Data-quality flags (data quality)
- **Question / hypothesis:** How complete is the source data? *Hypothesis: human-entered fields (receiver, humanitarian flag) are missing far more often than machine fields.*
- **Chart type & why:** Horizontal bar of percentages — directly comparable shares across different issues; colour = record type.
- **Axes:** x = share of records affected, percent; y = issue.
- **Caveat:** counted after ETL; a flag means "blank, inherited or doubtful", not "deleted".
- **Finding:** The hypothesis is confirmed: human-entered fields are highly unreliable, with 83% of records missing a humanitarian flag and 42% missing usable coordinates. This means any geographic or humanitarian totals calculated from this data are likely massive underestimates.

## C6 — Geographic project sites (geographic)
- **Question / hypothesis:** Where are project sites? *Hypothesis: concentrated in the populous north and east and around the big cities, thin in Balochistan.*
- **Chart type & why:** Scatter of longitude/latitude — each dot is one reported site, so spatial clusters show without needing a map file.
- **Axes:** x = longitude, degrees East; y = latitude, degrees North; colour = publisher type.
- **Caveat:** only locations with valid coordinates (about 40 % of all) are drawn; no borders (no base map offline); dots show reporting, not spending.
- **Finding:** The 8,074 valid sites show clear clustering around populated areas. However, because 42% of all locations were missing coordinates, this map represents a biased sample rather than a complete picture of where aid is physically delivered.

## C7 — Currency mix (data quality / coverage)
- **Question / hypothesis:** Why can't all amounts be added together? *Hypothesis: USD is about half of transactions; the rest is spread over many currencies.*
- **Chart type & why:** Vertical bar of shares — categorical comparison, USD highlighted.
- **Axes:** x = currency (ISO code); y = share of all transactions, percent.
- **Caveat:** no exchange-rate table in the data, so money charts exclude non-USD rows; totals are therefore lower bounds.
- **Finding:** The hypothesis was refuted: USD dominates far more than expected, making up 72% of all transactions. However, the remaining 28% is spread across many currencies, meaning our USD-only charts still exclude roughly a quarter of all financial activity.

## C8 — Commitment vs disbursement vs expenditure by status
- **Question / hypothesis:** Do closed projects deliver what they promised? *Hypothesis: closed projects show disbursement close to commitment; pipeline projects show little.*
- **Chart type & why:** Grouped bar — three related amounts side by side per status.
- **Axes:** x = activity status; y = million USD (all years).
- **Caveat:** the three are different events and must not be added; some publishers report only one type.
- **Finding:** The hypothesis is confirmed: finalising and closed projects delivered around 80% of their commitments ($34.2 billion and $17.1 billion respectively). In stark contrast, pipeline projects have barely started, delivering only 3% of their promised funds.

## C9 — Humanitarian vs development by year (time)
- **Question / hypothesis:** How big is humanitarian aid, and how much is unclassified? *Hypothesis: humanitarian share jumps in crisis years; a large part is unclassified.*
- **Chart type & why:** Stacked bar by year — shows both the total and the composition.
- **Axes:** x = year; y = disbursed, million USD; grey = no flag given.
- **Caveat:** most activities carry no humanitarian flag, so classified shares are partial.
- **Finding:** The hypothesis is confirmed: 91% of all funding is entirely unclassified by donors. Among the money that is classified, humanitarian aid spiked to its highest share of 76% in 2011, showing that donors do react to specific crises.

## C10 — Publisher × year heatmap
- **Question / hypothesis:** Which publishers are active in which years? *Hypothesis: a few publishers are steady, others appear in bursts.*
- **Chart type & why:** Heatmap — two categorical axes plus one magnitude; empty cells show gaps at a glance.
- **Axes:** x = year; y = publisher; colour and number = million USD.
- **Caveat:** square-root colour scale; gaps may be reporting gaps, not real gaps.
- **Finding:** Funding is highly concentrated in specific year-publisher combinations rather than being steady. For example, the World Bank alone contributed a massive $2.5 billion in 2023, while many other publisher-year combinations are completely empty.

---
## Checklist for the marker
- [x] ≥ 8 charts — 10 provided
- [x] ≥ 1 data-quality chart — C5 and C7
- [x] ≥ 1 time or geographic chart — C1, C9 (time), C6 (geographic)
- [x] every chart has: question, chart-type reason, labelled axes with units, 1–2 sentence finding
- [x] SQL produces each result set (`11_eda_queries.sql`), Python only plots (`charts.py`)