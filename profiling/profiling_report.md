# Profiling Report — IATI Aid Activities, Pakistan (Dataset 17)

**Group 04 · Section B** · Kaif Ali (004562) · M. Ibrahim (004457) · M. Arham Fareed (004561) · Instructor: Zafar Mehmood
**RDBMS:** MySQL 8 (Workbench) · **Plotting:** Python · Status: *Task 1 draft v1 — numbers computed from the supplied file by `profile.py`; re-confirm in MySQL with `profile.sql` (expected values are written beside each query).*

## 1. Source, licence, date
| Item | Value |
|---|---|
| Dataset | IATI Aid Activities – Pakistan (IATI Standard **v2.03**, XML) |
| Original source | IATI Registry – https://iatiregistry.org (filtered to Pakistan) — ⚠️ FILL IN the exact URL/query you or the instructor used |
| File supplied | `IATI_Dataset_-_Pakistan.xml`, 293,807,995 bytes (≈294 MB), 5,220,117 lines, UTF-8 |
| File generated | `generated-datetime="2026-12-04T06:29:25.797Z"` (root attribute) |
| Download date | ⚠️ FILL IN (date your group received/downloaded the file) |
| Licence | IATI data is licensed **per publisher** (commonly CC BY / ODC-BY style open licences). The 295 publisher refs are not individually checked here — ⚠️ FILL IN the licence statement from the Registry and cite it in the report; Task 8 discusses this. |

## 2. What the file is (plain English)
A single XML document holding **11,163 aid "activities"** (projects/programmes) published by **295 organisations** (313 spellings of their names). Each activity nests many children: money movements (**330,095 transactions**), budgets, sectors, countries, locations, participating organisations and links to other activities. A relational model has to *un-nest* this: one activity → many transactions, many sectors, many locations.

The structural scan found **237 distinct element paths** (`profiling/results/xml_inventory.csv`) including third-party extension namespaces (USAID, HDX, CGIAR, a Dutch "promeva" extension). Reading a flat CSV was not possible — the raw format is the problem — so `etl/00_xml_to_csv.py` flattens the XML into 11 raw CSVs **without changing any value** (see data dictionary rules S1–S3).

## 3. File inventory after structural flattening
| Staging table | Rows | Columns | Notes |
|---|---:|---:|---|
| stg_transaction | 330,095 | 26 | core financial facts (71 MB CSV) |
| stg_budget | 55,861 | 8 | |
| stg_related_activity | 50,374 | 3 | parent/child links |
| stg_participating_org | 43,466 | 7 | |
| stg_activity_date | 36,843 | 3 | |
| stg_location | 34,017 | 15 | 19,808 with coordinates |
| stg_recipient_country | 30,938 | 3 | |
| stg_sector | 23,411 | 5 | |
| stg_policy_marker | 22,546 | 5 | |
| stg_activity | 11,163 | 25 | one row per `<iati-activity>` |
| stg_recipient_region | 2,810 | 5 | |
| **Total** | **641,524** | | within the 1–5 M-row budget set by the brief |

Row counts of the shredded CSVs equal the element counts of the independent XML scan for every element (e.g. 330,095 `<transaction>`; 55,861 `<budget>`) → nothing lost in the flattening step. Hashes are in `shred_manifest_full.csv`.

## 4. Column profile — highlights (full detail: `column_profile.csv`)
| Table.column | Blank % | Distinct | Finding |
|---|---:|---:|---|
| activity.iati_identifier | 0 | 11,034 | 11,163 rows → **not unique** |
| activity.last_updated_datetime | 12.7 | 2,914 | missing for all 1,033 FCDO activities; range 2007-06-25 → 2026-12-04 |
| activity.default_currency | 5.7 | 19 | 634 blank; `gbp`, `USS` typos |
| activity.humanitarian | 64.2 | — | values `1,0,true,false,blank` |
| activity.hierarchy | 28.4 | — | `1,2,01,02,0,3,blank` |
| activity.activity_scope_code | 41.1 | — | |
| transaction.value_currency | 34.1 | 22 | blank ⇒ inherit activity default (always resolvable: 0 rows lack both) |
| transaction.tx_ref | 64.8 | — | and 52,794 rows share a ref inside one activity |
| transaction.provider_activity_id / receiver_activity_id | 82.6 / 86.5 | — | cross-publisher links are the exception |
| transaction.aid/finance/flow/tied codes | 73.8 / 86.7 / 93.6 / 97.3 | — | defaults live on the activity — must be inherited |
| transaction.sector_code | 91.8 | — | transaction-level sectors are rare |
| participating_org.org_ref | 20.5 | 2,708 | |
| location.admin_code | 59.9 | 319 | |
| sector.percentage | — | — | 216 vocabulary-groups do not sum to 100 |

## 5. Ranges and distributions
| Measure | Result |
|---|---|
| Activity status | Closed 4,498 · Finalisation 3,634 · Implementation 2,819 · Pipeline 198 · Cancelled 9 · Suspended 5 |
| Top publishers (activities) | USAID 1,038 · FCDO 1,033 · Sweden 812 · GlobalGiving 534 · WHO 439 · Gates Foundation 355 · BMZ 332 · Oxfam Novib 326 · CERF 299 |
| Publisher type | Government 46.7 % · Multilateral 24.6 % · International NGO 13.7 % · other public 4.0 % · foundation 3.6 % |
| Default currency | USD 5,485 · GBP 1,729 · EUR 1,653 · SEK 814 · blank 634 |
| Transaction type | 4 Expenditure 130,912 · 3 Disbursement 74,571 · 2 Outgoing commitment 51,671 · 1 Incoming funds 24,735 · 6 Loan repayment 16,405 · 5 Interest 16,036 · 11 Incoming commitment 14,180 · legacy D/C 1,242 |
| Transaction currency | 22 distinct codes (+ blank) incl. USD 165,762 · GBP 39,575 · EUR 5,925 · KRW 58 · XDR · XOF |
| Transaction value | min −115,065,405 · max 206,539,212,994 (KRW) · median ≈ 10,208 · 27,059 negative · 35,501 zero |
| Transaction date | 1919-06-01 → 2027-03-01; busiest years 2024 (38,430), 2020 (37,875), 2023 (36,775) |
| Recipient country | PK 6,975 rows · AF 643 · BD 565 · IN 532 · ET 492 … 208 distinct codes |
| Budget | 55,861 rows; type 1 original 28,120 · 2 revised 25,527 · blank 2,214 |

## 6. Anomaly register (each one becomes a rule in the Task 3 transformation log)
Severity: **H** = changes results if ignored · **M** = affects quality · **L** = cosmetic.

| ID | Finding | Rows | Sev | Proposed treatment (Fidelity vs Cleanliness) |
|---|---|---:|:-:|---|
| A-P3a | Duplicate `iati-identifier` (67 ids) | 129 surplus | H | Keep the latest `last_updated`; archive the others in a `*_rejected` table (flag, don't destroy) |
| A-P3b | Exact duplicate transactions | 9,042 | H | Keep first; move rest to reject table; log count |
| A18 | Transaction types sum to very different totals (USD: commitments 61.8 bn vs disbursements 19.6 bn) | — | H | Never sum across types; model `tx_type` dimension and filter explicitly |
| A09 | Currency blank on 112,492 transactions; 22 currencies | 112,492 | H | Inherit `default_currency`; keep native amount + currency; *no* silent FX conversion (flag column `is_usd`) |
| A17 | Values > 10¹⁰ (KRW) distort charts | 13 | H | Retain; analysis restricted to USD or converted at documented rate |
| neg/zero | Negative (27,059) and zero (35,501) amounts | 62,560 | M | Keep (reversals are real); add `is_reversal` flag |
| A10 | Dates before 1990 (850) or after file date (2) | 852 | M | Flag `date_suspect`, exclude from time charts, keep rows |
| A11 | Placeholder activity dates 1900-01-01 / 9999-12-31 | 11 | M | Set to NULL + flag |
| A12 | Budgets: negative 1,185; end < start 54; blank type 2,214 | 3,453 | M | Flag; swap not assumed |
| A13 | Latitude out of range (1: `106.93 −6.93`, i.e. Jakarta, lon/lat swapped or foreign point); 28 unparsable; only 8,074/19,808 points inside Pakistan | 29 + 11,734 | M | Parse to DECIMAL; invalid → NULL + flag; keep foreign points tagged `outside_pk` |
| A14 | Sector % not summing to 100 | 216 groups | M | Keep; normalise only inside views |
| A15 | Activities with no `recipient-country = PK` row | 4,188 | H | Scope decision: keep all, add `is_pakistan_scope` flag (regional/global/transaction-level country) |
| A16 | Status *Closed* without actual-end date | 372 | M | Flag, no invented dates |
| A01 | Activities with no transactions | 963 | M | Keep; appear as "no financial data" |
| A04 | Export artefact `comma` replacing "," in text | 2 titles · 118 descriptions · 129 sector names | L | Replace ` comma` pattern (rule documented; risk: genuine word "comma") |
| A05 | `+![cdata[…]]+` wrapper in sector names | 3,408 | L | Strip wrapper |
| A06/A07 | Mixed codes: hierarchy `01/02`, humanitarian `true/false`, tx type `D/C`, role words, date-type words | 178 / 164 / 1,242 / 81 / 50 | M | Map to canonical codes in lookup tables |
| A02/A03 | Whitespace in ids (2) and titles (510); blank title (1) | 513 | L | `TRIM`; blank title → "(untitled)" flag |
| enc | Replacement character � (encoding damage) in receiver names (28), descriptions (150), 1 title | 179 | L | Leave as is, flag; cannot be repaired reliably |
| org | 21 org refs with >1 name spelling; 3 names with >1 ref; case-variants of refs (2,709 vs 2,705 distinct) | — | M | Build `organisation` table on `UPPER(TRIM(ref))`, keep alias table |
| srs | CRS spelled 4 ways (+1 truncated) | 31 | L | Normalise to EPSG:4326 |
| ccy | `gbp` lower case (4), `USS` typo (1), `GLOBAL` as country (1) | 6 | L | Upper-case; unknown → NULL + flag |

## 7. Limits of this profile
- Blank = missing attribute **or** empty string: the XML cannot distinguish them (shredder writes `""`).
- Only the first narrative/sector/country inside nested transaction elements is kept (rules S1/S2); counts stay in `n_*` columns.
- Results, indicators, documents, planned disbursements and contact info are not loaded (listed in the dictionary).
- Numbers come from an independent Python pass; `profile.sql` (expected values inside) must be run in MySQL to confirm — differences would reveal a load problem.
