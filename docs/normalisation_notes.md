# Normalisation Notes — IATI Aid Activities, Pakistan (Task 2)

**Group 04 · Section B** · schema version **v1** (Checkpoint 1) · DDL: `sql/01_ddl.sql` · diagram: `docs/schema.mmd`

---

## 1. Schema in plain English (for the non-technical client)

Think of the database as a filing room with four shelves.

1. **Who** — `organisation`: every donor, agency, NGO or company, stored once. Different spellings of the same organisation are kept in `organisation_alias`, so "Sweden" or "SIDA" is never counted as two donors.
2. **What** — `activity`: one row per aid project (11,034 unique projects after removing 129 repeated records). Everything a project *has many of* sits in its own small table: its sectors, countries, regions, dates, budgets, locations, policy markers, participating organisations and links to parent/child projects.
3. **Money** — `aid_transaction`: one row per money movement (≈330 k). Each row says which project, what *kind* of movement (commitment, disbursement, expenditure…), the date, the amount **in its original currency**, and who paid whom. Nothing is converted to dollars behind the reader's back.
4. **Dictionaries** — 15 `ref_*` tables: what each code means ("4 = Closed"). They stop anyone typing an impossible code.

One extra table, `activity_financial_summary`, is a **deliberate shortcut**: a ready-made total per project so the client's most common question ("how much of the promised money was actually paid out?") answers instantly (§6).

Three `etl_*` tables record every cleaning decision, every row set aside, and the row-count proof (Task 3).

---

## 2. Functional dependencies (FDs)

Notation: `X → Y` means "X determines Y". Keys are underlined in the final table list (§5). FDs marked **⚠ violated in raw data** hold by design of the IATI standard but are broken by real publishers; the schema enforces them by *cleaning rules* (Task 3), not by hoping.

| # | FD | Meaning | Status |
|---|---|---|---|
| FD1 | `iati_identifier → every activity attribute` | an identifier names exactly one project | **⚠ violated: 67 ids appear 2+ times (129 surplus rows)** → de-duplicate, keep latest `last_updated` |
| FD2 | `org_ref → org_name, org_type` | an organisation id has one name/type | **⚠ violated: 21 refs have >1 name spelling; ref case varies (2,709 vs 2,705)** → `organisation` + `organisation_alias`, key on `UPPER(TRIM(ref))` |
| FD3 | `status_code → status_label` | | holds |
| FD4 | `tx_type_code → label, flow_class` | | holds (after mapping legacy letters D/C… through `ref_code_alias`) |
| FD5 | `(vocabulary, sector_code) → sector_name` | the name belongs to the code *within* a vocabulary | holds; `sector_code → name` alone would be **false** (codes repeat across vocabularies) |
| FD6 | `currency_code → currency_name`; `country_code → country_name` | | holds |
| FD7 | `(activity_id, vocabulary, sector_code) → percentage` | | holds after de-dup (443 repeated sector rows) |
| FD8 | `(activity_id, country_code) → percentage`; `(activity_id, vocabulary, region_code) → percentage` | | holds after de-dup (8 and 27 repeats) |
| FD9 | `(activity_id, org_id, role_code) → crs_channel_code, partner_activity_ref` | an organisation can hold several roles in one project | holds after de-dup (730 repeats) |
| FD10 | `(activity_id, vocabulary, marker_code) → significance`; `(vocabulary, marker_code) → marker_name` | | holds after de-dup (187 repeats) |
| FD11 | `tx_id → all transaction attributes` | surrogate key | holds |
| FD12 | `(activity_id, tx_ref) → tx_id` | the publisher's reference identifies a transaction | **✗ does NOT hold: 46,355 repeats** → `tx_ref` kept as an ordinary column, **surrogate key needed** |
| FD13 | `budget_id → …`, `location_id → …`, `activity_date_id → …` | surrogate keys (no natural key: 2,388 repeated budget rows, 83 activities with two dates of the same type) | holds |
| FD14 | `org_id → org_type_code, canonical_name` | | holds |
| FD15 | `(latitude, longitude) → in_pk_bbox` | derived value | **intentional redundancy** → generated column (§6, DN4) |
| FD16 | `tx_date → tx_year` | derived value | **intentional redundancy** → generated column (§6, DN2) |
| FD17 | `activity_id → totals in activity_financial_summary` | derived value | **intentional redundancy** (§6, DN1) |
| FD18 | `aid_type_code → label`; `finance_type_code → label`; `flow_type_code → label`; `collaboration_type_code → label` | | holds; unknown codes seen in the data are added with `is_standard = 0` |
| FD19 | `scope_basis → is_pakistan_scope` | | intentional redundancy → generated column (§6, DN3) |

---

## 3. Decomposition step by step

**Step 0 — Unnormalised form (UNF).** One IATI `<iati-activity>` is a nested document. As a single wide relation it would repeat every activity attribute once per transaction × sector × location × organisation… (a Cartesian blow-up: 330 k transactions × ~2 sectors × ~3 locations).

**Step 1 — 1NF (atomic values, no repeating groups).**
- Each repeating group becomes its own relation keyed by the parent: `aid_transaction`, `activity_budget`, `activity_sector`, `activity_country`, `activity_region`, `activity_location`, `activity_org`, `activity_date`, `activity_policy_marker`, `activity_relation`.
- Non-atomic fields are split: `<pos>"33.69 70.33"` → `latitude`, `longitude`; amount text `"4747470.00 "` → `DECIMAL(20,2)`; the timestamp text → `DATETIME`.
- *Result:* 10 child relations + `activity`.

**Step 2 — 2NF (remove partial dependencies on a composite key).** Examples found in the flattened relations:

| Relation (key) | Partial dependency | Fix |
|---|---|---|
| `activity_org(activity_id, org_ref, role)` | `org_ref → org_name, org_type` | move to `organisation` |
| `activity_sector(activity_id, vocabulary, code)` | `(vocabulary, code) → sector_name` | move to `ref_sector` |
| `activity_region(activity_id, vocabulary, code)` | `(vocabulary, code) → region_name` | `ref_region` |
| `activity_policy_marker(activity_id, vocabulary, code)` | `(vocabulary, code) → marker_name` | `ref_policy_marker` |

**Step 3 — 3NF (remove transitive dependencies).**

| Relation | Transitive chain | Fix |
|---|---|---|
| `activity` | `status_code → status_label` | `ref_activity_status` |
| `activity` | `reporting_org_ref → reporting_org_name, reporting_org_type` | `organisation` (`reporting_org_id` FK) |
| `activity`, `aid_transaction` | `aid/finance/flow/collaboration code → label` | four small `ref_*` tables |
| `aid_transaction` | `provider_ref → provider_name, provider_type`; same for receiver | `organisation` (two FKs) |
| `aid_transaction`, `activity_budget` | `currency_code → currency_name` | `ref_currency` |
| `aid_transaction` | `tx_type_code → label` | `ref_transaction_type` |
| `activity_country`, `aid_transaction` | `country_code → country_name` | `ref_country` |

**Step 4 — BCNF check (every determinant must be a candidate key).**

| Table | Candidate keys | Other determinants? | BCNF? |
|---|---|---|---|
| `organisation` | `org_id`, `org_key`, `org_ref` (non-null) | none | ✅ |
| `activity` | `activity_id`, `iati_identifier`, `source_seq` | none (`scope_basis → is_pakistan_scope` is a generated column, §6) | ✅ |
| `activity_org` | `(activity_id, org_id, role_code)` | none | ✅ |
| `activity_sector / _country / _region / _policy_marker` | their composite PKs | none | ✅ |
| `ref_sector` | `(vocabulary_code, sector_code)` | `sector_name → code`? **No** — names repeat across vocabularies | ✅ |
| `aid_transaction` | `tx_id` | `tx_date → tx_year` (generated) | ✅ except DN2 (declared) |
| `activity_location` | `location_id` | `(lat, lon) → in_pk_bbox` (generated) | ✅ except DN4 (declared) |
| `activity_budget`, `activity_date` | surrogate keys | none | ✅ |

**Where BCNF was deliberately *not* pushed further ("where practical")**
- `aid_transaction.provider_activity_ref → provider_org_id` would hold *if* the referenced activity were always in this file. It is not: only about 17 % of transactions carry the ref and many point at other publishers, so a decomposition would need a nullable FK that is NULL most of the time and add a join to every money query for no integrity gain.
- `activity_relation.related_identifier → related_activity_id` is similarly partial (58 % of links resolve inside the file); the resolved id is stored as a nullable FK **and** the original identifier is kept so no link is lost.

---

## 4. Mapping: XML element → table

| XML element | Table | Rows expected (raw → final target) |
|---|---|---|
| `iati-activity` | `activity` | 11,163 → 11,034 (129 duplicates set aside) |
| `reporting-org`, `participating-org`, `provider-org`, `receiver-org` | `organisation` (+ `organisation_alias`), `activity_org` | ≈ 9.6 k distinct organisations |
| `activity-date` | `activity_date` | 36,843 |
| `sector` | `activity_sector` + `ref_sector` | 23,411 |
| `recipient-country` / `recipient-region` | `activity_country` / `activity_region` | 30,938 / 2,810 |
| `policy-marker` | `activity_policy_marker` + `ref_policy_marker` | 22,546 |
| `related-activity` | `activity_relation` | 50,374 |
| `budget` | `activity_budget` | 55,861 |
| `transaction` | `aid_transaction` | 330,095 (9,042 exact duplicates set aside) |
| `location` | `activity_location` | 34,017 |
| *(not loaded)* | results/indicators, documents, planned disbursements, contact-info (privacy) | see data dictionary |

Final row counts are *proved* in Task 3 (`etl_row_reconciliation.unexplained_rows = 0`).

---

## 5. Keys and constraints — what each protects against

| Source problem (from profiling) | Schema feature |
|---|---|
| 67 repeated activity ids | `UNIQUE (iati_identifier)` (binary collation: exact, case-sensitive) + rejected copies logged in `etl_rejected_row` |
| Impossible codes (tied status `C01`, significance 3/4, scope 0, class 0) | `CHECK … IN (…)` on the column; ETL turns the value into NULL and logs it; raw value stays in `stg_*` |
| Codes not in the standard list (aid types `1`,`2`,`110`; finance `1100`) | FK to `ref_*` with `is_standard = 0` rows — **kept, not dropped** (fidelity) |
| Blank currency (112,492 tx) | `currency_code NOT NULL` + `currency_inherited` flag (value taken from `activity.default_currency`) |
| Negative amounts (27,059) | allowed (reversals are real); no CHECK on sign |
| Budget end before start (54) | `CHECK (is_date_suspect = 1 OR period_end >= period_start)` — the rule is real, the 54 exceptions are *flagged*, not hidden |
| Placeholder dates 1900-01-01 / 9999-12-31 | `date_value NULL` + `is_placeholder`; `CHECK (date_value IS NOT NULL OR is_placeholder = 1)` |
| Latitude 106.9 / unparsable coordinates | `CHECK` lat −90…90, lon −180…180, *pair* CHECK (both or neither), `is_coord_suspect` |
| Percentages −4.5 / 104.5 / 194.89 | `CHECK 0…100`, offending values → NULL + log |
| Mixed spellings (`true`, `01`, `D`, `Funding`) | `ref_code_alias` mapping table (data-driven, reviewable) |
| Typed totals must not silently disagree with detail | summary table generated + reconciliation query (Task 3/6) |
| Orphans | 37 foreign keys; `ON DELETE CASCADE` only for child → activity; `RESTRICT` everywhere a lookup/organisation is referenced |

**Data types chosen:** `DECIMAL(20,2)` for money (largest source value 2.07 × 10¹¹ fits; never FLOAT); `DATE` for dates; `DECIMAL(10,7)` for coordinates (≈1 cm; source has 7 decimals); `TINYINT UNSIGNED` for small codes; `INT UNSIGNED` surrogate keys (≤ 4.29 billion).

---

## 6. Deliberate denormalisation (rubric: "at least one, justified")

### DN1 — `activity_financial_summary` (main decision)
| | |
|---|---|
| **What** | One row per activity: counts and USD totals of incoming funds, commitments (type 2), disbursements (type 3), expenditure (type 4), first/last transaction date, and `delivery_rate = disbursed ÷ committed` (generated column). |
| **Why (performance + usability)** | BQ1 and BQ3 need totals per activity or per donor. Without the table, every such query scans and groups **330,095** rows and joins them to activities; with it, the query touches **≈11 k** rows. The client also gets the headline number without writing a 5-line `CASE` query. |
| **Redundancy / risk** | Every figure can be recomputed from `aid_transaction`; if a transaction changes and the summary doesn't, the two disagree. |
| **Control** | (a) built from `aid_transaction` at the end of `03_transform.sql`; (b) kept in sync by triggers in `09_triggers.sql` (Task 6, which also earns the "summary table maintained by trigger" mark); (c) a *reconciliation query* — summary vs. recomputed totals must return 0 differing rows — is part of the verification script. |
| **Why USD only** | Amounts exist in 22 currencies. Converting would need exchange rates we do not have; summing mixed currencies would be wrong. The summary therefore adds **only transactions whose own currency is USD** and says so in its column names. (USD is the largest currency: 165,762 of 330,095 rows state it explicitly; rows that inherit a USD default are added in Task 3.) |
| **Evidence plan (Task 5)** | `EXPLAIN ANALYZE` of "delivery rate per donor" on (i) base tables, (ii) summary table: report rows scanned, time, cost; also report the storage and write-cost of keeping it. If it does *not* help measurably we say so and justify keeping/dropping it. |

### DN2 — `aid_transaction.tx_year` (generated, stored)
Derived from `tx_date`; makes "per year" queries and an index on year cheap. Because it is a **generated column** the database computes it, so it cannot become inconsistent. Cost: 2 bytes/row.

### DN3 — `activity.scope_basis` + generated `is_pakistan_scope`
The raw file mixes Pakistan-specific projects with regional/global ones. Rule (first match wins):
`country` = activity lists recipient-country PK → `tx_country` = any of its transactions has recipient country PK → `location` = any location inside the Pakistan bounding box → `title` = title mentions "Pakistan" → otherwise `none`.
Measured on the raw data (before de-duplication): **6,975 + 1,569 + 748 = 9,292 activities in scope by structured evidence** (+ up to 162 more by title), **≈1,871 out of scope**. Storing the reason (`scope_basis`) lets the client and the viva panel audit every decision; the 0/1 flag is generated from it. ⚠️ **Group decision to confirm:** keep all activities and filter with the flag (recommended, reversible) versus delete out-of-scope rows (irreversible).

### DN4 — `activity_location.in_pk_bbox` (generated, stored)
Rough bounding box (lat 23.5–37.2, lon 60.8–77.9). Used by the geographic query and chart; generated, so always consistent with the coordinates. Not a legal boundary — border areas are approximate.

### What I chose **not** to denormalise
- Organisation names are **not** copied into `activity` or `aid_transaction` (renames would need many updates; the join is cheap with the FK index).
- No pre-converted USD amount column (would hide an assumption).
- `reporting_org_id` is **not** copied into `aid_transaction`: possible speed-up for BQ1, but a textbook transitive redundancy — only added if Task 5 proves the join is the bottleneck.

---

## 7. Section 6 tensions — decisions made so far

| Tension | Task 2 decision | Evidence still to produce |
|---|---|---|
| Integrity vs speed | 3NF + 37 FKs + 26 CHECKs; **one** summary table plus 3 generated columns as the only redundancy | Task 5: EXPLAIN before/after for DN1; cost of FK checks on load |
| Fidelity vs cleanliness | *Never delete silently.* Bad value → NULL + flag column or log row; duplicates → `etl_rejected_row`; raw text stays in `stg_*` | Task 3: transformation log + reconciliation |
| Storage vs performance | Baseline = PK/UNIQUE/FK indexes only; every extra index must justify itself with a measurement (`01_indexes_plan.md`) | Task 5: index size (`information_schema`) vs speed-up |
| Depth vs clarity | Plain-English model (§1) for the client, FD tables for the technical reviewer | Task 9 |
| Speed of delivery vs reproducibility | Everything is a numbered script; DDL is re-runnable; no manual table edits | README rebuild order |

---

## 8. Assumptions and open items
- ⚠️ **Scope** (DN3) — group to confirm "keep + flag".
- ⚠️ Code-list labels in the seed `INSERT`s are typed from the IATI 2.03 standard; verify at <https://iatistandard.org/en/iati-standard/203/codelists/>.
- `C → 2` and `IR → 5` in `ref_code_alias` are interpretations of IATI 1.x letter codes (only `C` occurs in the data: 81 rows; `D` = 1,161 rows is unambiguous); flagged in the transformation log.
- Transaction-level `sector_code` has no vocabulary (the shredder did not capture it) → no FK; analysis uses `activity_sector`.
- `ref_country.country_name` is empty except `PK`; optional enrichment, not needed for any business question.
- Final tables use collation `utf8mb4_0900_ai_ci`; staging uses `utf8mb4_bin`. Text joins in Task 3 therefore carry an explicit `COLLATE`.

## 9. Schema change log (Section 7: record every change after Checkpoint 1)
| Date | Change | Reason | Affected scripts |
|---|---|---|---|
| v1 | Initial schema (Checkpoint 1) | — | `01_ddl.sql` |
| v2 | `activity_region.region_code` and `ref_region.region_code` widened `VARCHAR(20)` → `VARCHAR(40)` | Task 3 profiling found region codes up to 31 characters; load would fail in strict mode | `01_ddl.sql` |
| v2 | Added `aid_transaction.is_amount_outlier` | Task 3 rule R33: extreme amounts are flagged, never deleted | `01_ddl.sql`, `03_transform.sql` |
| v2 | `02_staging.sql` made non-destructive (no `DROP DATABASE`) | `01_ddl.sql` must be able to run before it | `02_staging.sql` |
| v2 | `03_transform.sql` adds `stg_row_id` (auto-increment key) to 10 staging tables | identify exactly which raw row was rejected | `03_transform.sql` |
