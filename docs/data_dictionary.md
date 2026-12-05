# Data Dictionary v1 — IATI Aid Activities, Pakistan (Dataset 17)

*Group 04 · Section B · Course: Advanced DBMS CCP · v1 = raw/staging layer. Task 2 will add the typed, normalised layer.*

**How to read:** `Blank %` and `Distinct` are measured on the **full file** (11,163 activities) by `profile.py` (`profiling/results/column_profile.csv`). `Staging type` is always text (fidelity); the target type comes in Task 2.

**Shredder rules** — S1: only the first `<narrative>` of any text element is kept. S2: only the first `<sector>` / `<recipient-country>` inside a transaction is kept (counts retained in `n_*`). S3: `<contact-info>` (names, e-mails, phones) is deliberately NOT extracted (privacy). Missing attribute/element = empty string.

**Not extracted (scope decision):** `result`/`indicator` (18,371 results), `planned-disbursement` (4,831), `document-link` (28,170), `conditions`, `tag`, `country-budget-items`, `humanitarian-scope`, `legacy-data`, `other-identifier`, `crs-add`, third-party extension elements (usaid/humdata/cgiar namespaces). Reason: not needed by the business questions; counted in `xml_inventory.csv` so nothing is hidden. ⚠️ If the group wants results/indicators for a question, add a table.


## `stg_activity` — One row per `<iati-activity>` = one aid activity/project as reported by one publisher. ⚠️ `iati_identifier` is NOT unique (67 ids repeat).

| Field | Staging type | Blank % | Distinct | Meaning / allowed values |
|---|---|---:|---:|---|
| `activity_seq` | text | 0.0 | 11,163 | Surrogate key assigned by the shredder in file order (1..11,163). Links every child table. Not in source. |
| `iati_identifier` | text | 0.0 | 11,034 | `<iati-identifier>` – publisher-assigned activity id, normally prefixed by the reporting-org ref (e.g. `GB-1-200697-101`). Natural key *intended* to be unique. |
| `last_updated_datetime` | text | 12.7 | 2,914 | `@last-updated-datetime` – when the publisher last changed the record (ISO 8601). Used for timeliness. |
| `xml_lang` | text | 8.2 | 9 | `@xml:lang` – default language of narrative text (en, EN, fr…). Case varies. |
| `default_currency` | text | 5.7 | 19 | `@default-currency` – ISO 4217 currency assumed for any monetary value lacking its own `@currency`. Contains `gbp` (lower case) and `USS` (typo). |
| `hierarchy` | text | 28.4 | 6 | `@hierarchy` – 1 = top-level/parent, 2 = child/component, 3 = grand-child. Variants `01`,`02`,`0` exist. |
| `humanitarian` | text | 64.2 | 4 | `@humanitarian` – 1/true = humanitarian activity, 0/false = not. Mixed spellings. |
| `linked_data_uri` | text | 96.8 | 66 | `@linked-data-uri` – URL of RDF description of the activity (rarely given). |
| `budget_not_provided` | text | 95.6 | 2 | `@budget-not-provided` – codelist BudgetNotProvided: publisher states why no budget is given (4.4% of activities carry it). |
| `reporting_org_ref` | text | 0.0 | 295 | `<reporting-org>/@ref` – IATI organisation identifier of the publisher (e.g. `XM-DAC-12-1`). Case varies for one ref. |
| `reporting_org_type` | text | 0.0 | 10 | `<reporting-org>/@type` – OrganisationType codelist (see §Code lists). |
| `reporting_org_secondary` | text | 72.2 | 3 | `<reporting-org>/@secondary-reporter` – 1 = publisher reports on behalf of a funder (not primary source). |
| `reporting_org_name` | text | 0.0 | 313 | First `<narrative>` of `<reporting-org>`. 313 distinct names for 295 refs (21 refs have >1 spelling). |
| `title` | text | 0.0 | 8,674 | First `<narrative>` of `<title>` – activity name. May carry `comma` artefacts and trailing whitespace. |
| `description_first` | text | 1.5 | 8,223 | First `<narrative>` of the first `<description>` (any type). Free text up to 26,864 chars. |
| `activity_status_code` | text | 0.0 | 6 | `<activity-status>/@code` – ActivityStatus codelist: 1 Pipeline/identification, 2 Implementation, 3 Finalisation, 4 Closed, 5 Cancelled, 6 Suspended. |
| `activity_scope_code` | text | 41.1 | 9 | `<activity-scope>/@code` – ActivityScope: geographic reach (1 global … 8 single location). ⚠️ verify full list in IATI codelist. |
| `collaboration_type_code` | text | 25.1 | 7 | `<collaboration-type>/@code` – CollaborationType: 1 Bilateral, 2 Multilateral (inflows), 3 Bilateral core to NGOs, 4 Multilateral outflows, 6 Private-sector outflows, 7 Bilateral ex-post NGO, 8 Triangular. |
| `default_flow_type_code` | text | 21.9 | 9 | `<default-flow-type>/@code` – FlowType: 10 ODA, 20 OOF, 30 Private grants, 35 Private market, 36 FDI, 40 Non-flow, 50 Other. |
| `default_finance_type_code` | text | 28.5 | 13 | `<default-finance-type>/@code` – FinanceType (e.g. 110 Standard grant, 410 Aid loan, 421 Standard loan, 422 Reimbursable grant). |
| `default_aid_type_code` | text | 16.2 | 17 | `<default-aid-type>/@code` – AidType (A01 general budget support … C01 project-type interventions, D02 other technical assistance, etc.). |
| `default_tied_status_code` | text | 25.5 | 3 | `<default-tied-status>/@code` – TiedStatus: 3 Partially tied, 4 Tied, 5 Untied. |
| `capital_spend_pct` | text | 65.2 | 42 | `<capital-spend>/@percentage` – share of the activity that is capital expenditure (0–100). |
| `n_transactions` | text | 0.0 | 439 | Derived by shredder: count of `<transaction>` children (helps reconcile). |
| `n_title_narratives` | text | 0.0 | 7 | Derived by shredder: number of `<narrative>` in `<title>` (translations; only the first kept). |

## `stg_activity_date` — One row per `<activity-date>`.

| Field | Staging type | Blank % | Distinct | Meaning / allowed values |
|---|---|---:|---:|---|
| `activity_seq` | text | 0.0 | 11,163 | FK → raw_activity. |
| `date_type` | text | 0.0 | 6 | `@type` – 1 planned start, 2 actual start, 3 planned end, 4 actual end. Words `start-actual`/`end-actual` also appear (50 rows). |
| `iso_date` | text | 0.0 | 4,671 | `@iso-date` – YYYY-MM-DD. Contains placeholders 1900-01-01 and 9999-12-31. |

## `stg_participating_org` — One row per `<participating-org>` (organisation involved in the activity).

| Field | Staging type | Blank % | Distinct | Meaning / allowed values |
|---|---|---:|---:|---|
| `activity_seq` | text | 0.0 | 11,163 | FK → raw_activity. |
| `org_ref` | text | 20.5 | 2,708 | `@ref` – IATI org id (20% blank). |
| `org_type` | text | 9.7 | 16 | `@type` – OrganisationType. |
| `org_role` | text | 0.0 | 6 | `@role` – 1 Funding, 2 Accountable, 3 Extending, 4 Implementing. Words `Funding`/`Implementing` appear (81 rows). |
| `org_name` | text | 4.2 | 5,967 | First `<narrative>`; 51 rows are masked as `*****`. |
| `activity_id` | text | 92.5 | 1,319 | `@activity-id` – the org's own activity id (cross-reference to another publisher). |
| `crs_channel_code` | text | 89.0 | 94 | `@crs-channel-code` – OECD CRS channel code (e.g. 13000 = Government of Japan). |

## `stg_sector` — One row per `<sector>` of an activity (one activity can have many sectors; percentages should sum to 100 per vocabulary).

| Field | Staging type | Blank % | Distinct | Meaning / allowed values |
|---|---|---:|---:|---|
| `activity_seq` | text | 0.0 | 8,852 | FK → raw_activity. |
| `sector_code` | text | 0.3 | 1,221 | `@code` – meaning depends on `vocabulary`. Vocabulary 1 → 5-digit DAC purpose code; 98/99 → publisher's own free-text codes (hence 3,026 non-numeric codes, legitimate). |
| `vocabulary` | text | 3.4 | 12 | `@vocabulary` – 1 OECD DAC CRS 5-digit; 2 OECD DAC 3-digit; 98/99 reporting-org vocabularies; other numbers = other classification schemes ⚠️ verify each against IATI SectorVocabulary codelist. Blank (796) ⇒ default to 1 per IATI rules. |
| `percentage` | text | 10.2 | 2,293 | `@percentage` – share (0–100) of the activity in this sector. |
| `sector_name` | text | 32.9 | 1,514 | First `<narrative>`; 3,408 wrapped as `+![cdata[…]]+`, 129 with `comma` artefact. |

## `stg_recipient_country` — One row per `<recipient-country>` (activity-level).

| Field | Staging type | Blank % | Distinct | Meaning / allowed values |
|---|---|---:|---:|---|
| `activity_seq` | text | 0.0 | 8,145 | FK → raw_activity. |
| `country_code` | text | 0.1 | 208 | `@code` – ISO 3166-1 alpha-2 (PK = Pakistan). One row `GLOBAL` is not a valid ISO code. |
| `percentage` | text | 8.5 | 1,906 | `@percentage` – share of activity going to that country. |

## `stg_recipient_region` — One row per `<recipient-region>` (e.g. 998 = Bilateral, unspecified; 289 = South of Sahara…).

| Field | Staging type | Blank % | Distinct | Meaning / allowed values |
|---|---|---:|---:|---|
| `activity_seq` | text | 0.0 | 2,089 | FK → raw_activity. |
| `region_code` | text | 5.1 | 51 | `@code` – region code in `vocabulary`. |
| `vocabulary` | text | 66.4 | 3 | `@vocabulary` – 1 = OECD DAC region codes, 99 = reporting org. |
| `percentage` | text | 17.1 | 562 | `@percentage`. |
| `region_name` | text | 50.0 | 94 | First `<narrative>`. |

## `stg_transaction` — One row per `<transaction>` = a money movement or commitment. **The largest table (330,095 rows) and the core of any financial analysis.**

| Field | Staging type | Blank % | Distinct | Meaning / allowed values |
|---|---|---:|---:|---|
| `activity_seq` | text | 0.0 | 10,200 | FK → raw_activity. |
| `tx_ref` | text | 64.8 | 67,088 | `@ref` – publisher's transaction id (65% blank; non-unique within activity). |
| `humanitarian` | text | 82.9 | 4 | `@humanitarian` – 1/true/0/false. |
| `tx_type_code` | text | 0.0 | 13 | `<transaction-type>/@code` – 1 Incoming Funds, 2 Outgoing Commitment, 3 Disbursement, 4 Expenditure, 5 Interest Payment, 6 Loan Repayment, 7 Reimbursement, 8 Purchase of Equity, 9 Sale of Equity, 10 Credit Guarantee, 11 Incoming Commitment. Legacy v1 letters: `D`=Disbursement, `C`=Commitment (1,242 rows). |
| `tx_date` | text | 0.0 | 6,199 | `<transaction-date>/@iso-date` – date of the transaction (YYYY-MM-DD). |
| `value_amount` | text | 0.0 | 207,316 | `<value>` text – amount in `value_currency`; may carry padding spaces; can be negative (reversals) or zero. |
| `value_currency` | text | 34.1 | 22 | `<value>/@currency` – ISO 4217; blank (34%) ⇒ inherit activity `default_currency`. |
| `value_date` | text | 0.0 | 6,198 | `<value>/@value-date` – date used to convert to USD (exchange-rate date). |
| `provider_ref` | text | 32.5 | 662 | `<provider-org>/@ref` |
| `provider_type` | text | 44.4 | 16 | `<provider-org>/@type` |
| `provider_activity_id` | text | 82.6 | 1,564 | `<provider-org>/@provider-activity-id` – link to the funder's own activity. |
| `provider_name` | text | 20.7 | 1,788 | First narrative of provider-org. |
| `receiver_ref` | text | 54.9 | 1,720 | `<receiver-org>/@ref` |
| `receiver_type` | text | 48.3 | 16 | `<receiver-org>/@type` |
| `receiver_activity_id` | text | 86.5 | 15,915 | `<receiver-org>/@receiver-activity-id`. |
| `receiver_name` | text | 26.0 | 5,165 | First narrative of receiver-org; 28 rows contain � (encoding damage). |
| `tx_description` | text | 28.9 | 26,951 | First narrative of `<description>`; 150 rows contain �. |
| `aid_type_code` | text | 73.8 | 21 | `<aid-type>/@code`. |
| `finance_type_code` | text | 86.7 | 10 | `<finance-type>/@code`. |
| `flow_type_code` | text | 93.6 | 7 | `<flow-type>/@code`. |
| `tied_status_code` | text | 97.3 | 4 | `<tied-status>/@code`. |
| `disbursement_channel_code` | text | 79.6 | 4 | `<disbursement-channel>/@code` – 1 money to government, 2 to NGO/multilateral, 3 to bank account of recipient, 4 other. |
| `sector_code` | text | 91.8 | 219 | FIRST `<sector>/@code` inside the transaction (rule S2). |
| `recipient_country_code` | text | 84.7 | 193 | FIRST `<recipient-country>/@code` inside the transaction (rule S2). |
| `n_sectors` | text | 0.0 | 9 | Derived: number of `<sector>` in the transaction. |
| `n_recipient_countries` | text | 0.0 | 2 | Derived: number of `<recipient-country>` in the transaction. |

## `stg_budget` — One row per `<budget>` (planned spend for a period).

| Field | Staging type | Blank % | Distinct | Meaning / allowed values |
|---|---|---:|---:|---|
| `activity_seq` | text | 0.0 | 6,572 | FK → raw_activity. |
| `budget_type` | text | 4.0 | 2 | `@type` – 1 Original, 2 Revised (2,214 blank). |
| `budget_status` | text | 25.1 | 2 | `@status` – 1 Indicative, 2 Committed. |
| `period_start` | text | 0.0 | 1,666 | `<period-start>/@iso-date`. |
| `period_end` | text | 0.0 | 1,188 | `<period-end>/@iso-date` – 54 rows precede their start; placeholder 9999-12-31. |
| `value_amount` | text | 0.0 | 17,646 | `<value>` text; 1,185 negative. |
| `value_currency` | text | 15.0 | 13 | `<value>/@currency`. |
| `value_date` | text | 0.0 | 2,217 | `<value>/@value-date`. |

## `stg_location` — One row per `<location>` (a place where the activity happens).

| Field | Staging type | Blank % | Distinct | Meaning / allowed values |
|---|---|---:|---:|---|
| `activity_seq` | text | 0.0 | 4,901 | FK → raw_activity. |
| `location_ref` | text | 89.2 | 668 | `@ref` – publisher's location id. |
| `location_name` | text | 2.5 | 2,368 | First narrative of `<name>`. |
| `location_description` | text | 53.9 | 583 | First narrative of `<description>` (up to 6,540 chars). |
| `location_reach_code` | text | 36.9 | 2 | `<location-reach>/@code` – 1 activity happens here, 2 beneficiaries are here. |
| `location_id_vocab` | text | 48.2 | 5 | `<location-id>/@vocabulary` – G1 GeoNames, G2 OpenStreetMap. |
| `location_id_code` | text | 50.2 | 1,133 | `<location-id>/@code`. |
| `admin_vocab` | text | 57.9 | 3 | `<administrative>/@vocabulary` – gazetteer for the admin code (G1 GeoNames, G2 OpenStreetMap, A1–A4 national/UN/ISO schemes ⚠️ verify). |
| `admin_level` | text | 95.2 | 4 | `<administrative>/@level` – 0 country, 1 province, 2 district…. |
| `admin_code` | text | 59.9 | 319 | `<administrative>/@code` (first only). |
| `exactness_code` | text | 40.8 | 2 | `<exactness>/@code` – 1 exact, 2 approximate. |
| `location_class_code` | text | 48.8 | 5 | `<location-class>/@code` – 1 admin region, 2 populated place, 3 structure, 4 other topographical feature. |
| `feature_designation_code` | text | 57.7 | 14 | `<feature-designation>/@code` – GeoNames feature code (e.g. PPL). |
| `point_srs` | text | 41.3 | 4 | `<point>/@srsName` – should be `http://www.opengis.net/def/crs/EPSG/0/4326` (4 spellings + 1 truncated). |
| `point_pos` | text | 41.8 | 2,835 | `<point>/<pos>` – `"latitude longitude"` in WGS-84, space separated. |

## `stg_related_activity` — One row per `<related-activity>` (links between activities, incl. parent→child).

| Field | Staging type | Blank % | Distinct | Meaning / allowed values |
|---|---|---:|---:|---|
| `activity_seq` | text | 0.0 | 3,813 | FK → raw_activity. |
| `related_ref` | text | 0.0 | 19,525 | `@ref` – iati-identifier of the other activity. |
| `related_type` | text | 0.0 | 5 | `@type` – 1 Parent, 2 Child, 3 Sibling, 4 Co-funded, 5 Third party. **Basis for the recursive CTE in Task 4.** |

## `stg_policy_marker` — One row per `<policy-marker>`.

| Field | Staging type | Blank % | Distinct | Meaning / allowed values |
|---|---|---:|---:|---|
| `activity_seq` | text | 0.0 | 4,220 | FK → raw_activity. |
| `marker_code` | text | 0.0 | 58 | `@code` – in vocabulary 1 (OECD DAC): 1 Gender equality, 2 Aid to environment, 3 Participatory dev/good governance, 4 Trade development, 5 Biodiversity, 6 Climate mitigation, 7 Climate adaptation, 8 Desertification, 9 RMNCH. |
| `vocabulary` | text | 13.3 | 2 | `@vocabulary` – 1 OECD DAC; 99 publisher-defined. |
| `significance` | text | 5.6 | 5 | `@significance` – 0 not targeted, 1 significant, 2 principal. |
| `marker_name` | text | 46.5 | 93 | First narrative. |

## Code lists used above (IATI Standard 2.03)

| Codelist | Code → meaning |
|---|---|
| **OrganisationType** | 10 Government · 15 Other public sector · 21 International NGO · 22 National NGO · 23 Regional NGO · 24 Partner-country NGO · 30 Public-private partnership · 40 Multilateral · 60 Foundation · 70 Private sector · 80 Academic/research · 90 Other |
| **ActivityStatus** | 1 Pipeline · 2 Implementation · 3 Finalisation · 4 Closed · 5 Cancelled · 6 Suspended |
| **TransactionType** | 1 Incoming funds · 2 Outgoing commitment · 3 Disbursement · 4 Expenditure · 5 Interest payment · 6 Loan repayment · 7 Reimbursement · 8 Purchase of equity · 9 Sale of equity · 10 Credit guarantee · 11 Incoming commitment · (v1 legacy: D Disbursement, C Commitment) |
| **OrganisationRole** | 1 Funding · 2 Accountable · 3 Extending · 4 Implementing |
| **ActivityDateType** | 1 Planned start · 2 Actual start · 3 Planned end · 4 Actual end |
| **BudgetType / BudgetStatus** | 1 Original, 2 Revised / 1 Indicative, 2 Committed |
| **TiedStatus** | 3 Partially tied · 4 Tied · 5 Untied |
| **PolicySignificance** | 0 Not targeted · 1 Significant · 2 Principal |
| **RelatedActivityType** | 1 Parent · 2 Child · 3 Sibling · 4 Co-funded · 5 Third party |
| **GeographicExactness / LocationReach** | 1 Exact, 2 Approximate / 1 Activity, 2 Beneficiaries |

⚠️ **VERIFY**: I wrote these from the IATI 2.03 standard from memory; before submission, tick each against https://iatistandard.org/en/iati-standard/203/codelists/ . Codes for ActivityScope, SectorVocabulary (other than 1, 2, 98, 99), FinanceType, AidType and AdministrativeVocabulary are summarised, not exhaustive — the viva may ask for any code that appears in a chart.
