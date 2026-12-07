# critical_evaluation.md — Task 8: Critical Evaluation, Ethics and Limitations

**Project:** IATI Aid Activities – Pakistan (Dataset 17) · **Group 04, Section B** · Kaif Ali (004562) · M. Ibrahim (004457) · M. Arham Fareed (004561) · Instructor: Zafar Mehmood

> **Reading guide.** Numbers marked *(raw)* were measured by streaming the supplied XML (IATI v2.03, generated 2026-12-04, 11,163 activities, 330,095 transactions). Numbers marked *(final)* come from the cleaned MySQL database. Run `12_eval_evidence.sql` (E1–E14), screenshot each result, and replace any ⚠️CONFIRM figure with your own post-ETL number. This file contains no generic filler: every limitation names the evidence and says which of our results it affects.

## 1. What this dataset is, and what that means
IATI (International Aid Transparency Initiative) is a **voluntary publishing standard**: each aid organisation chooses what to publish, how often, and how completely. Our file is a snapshot of what **294–295 publishers** (294 after upper-casing identifiers, 295 case-sensitive) have chosen to list for Pakistan. It is therefore a record of *reported aid activity*, not a measurement of aid itself. Everything below follows from that.

## 2. Limitations of the data

### 2.1 Coverage — who is in and who is out
| Evidence | Meaning for our results |
|---|---|
| 294 publishers; the biggest are FCDO (UK, ≈1,030–1,070 activities), USAID (1,038), Sweden (812), GlobalGiving (534), WHO (439), Gates Foundation (355) *(raw)* | The picture is dominated by Western bilateral donors, UN agencies and foundations that publish to IATI. |
| A name search for Japan found only 2 activities each for JICA and the Foreign Ministry; no Chinese, Saudi or Kuwaiti publisher was found *(raw)* | Large lenders and donors that publish little or nothing to IATI are **absent by definition**, not small. Rankings such as Q1/C2 are rankings of *reporters*, not of donors. |
| Pakistan's own government spending, remittances, private investment and military aid are not donor activities | "Aid" in this dataset is only the donor-reported slice. |
| Only 6,890 of 11,034 activities name Pakistan as recipient country; 1,569 do so only inside a transaction, 748 only through a map location, 160 only through the word "Pakistan" in the title, and **1,667 show no evidence at all** *(final, rules R80–R84)* | The scope flag `is_pakistan_scope` is a judgement, and the 160 title-only activities are the weakest. Regional or global programmes that include Pakistan are partly included and partly not; their Pakistan share is not separable. |
| 3,263 of 11,196 contact blocks name a person; 18,371 results, 28,170 documents and 4,831 planned disbursements exist in the file but were **not loaded** *(raw, rules R90/R91)* | We cannot say anything about results, documents or future plans. |

### 2.2 Reporting bias (voluntary reporting)
- **Self-selection of what to publish.** Publishers decide the level of detail. Of USD disbursement transactions, only **26 %** name a receiving organisation *(raw)*, so "who received the money" is unknown for three quarters of the flow.
- **Reporting quality is not delivery quality.** A publisher that records every payment and every commitment will show a *lower* delivery rate (Q9, C4, C8) than one that publishes only commitments or only round totals. Ranking publishers by delivery rate therefore partly ranks bookkeeping, not performance. Q8 shows which publishers report commitments but never disbursements.
- **Survivor / snapshot bias.** The Registry holds what publishers currently list. Activities that a publisher removed, or that were never published, cannot appear. The share of activities updated in 2026 is 6,595 of 11,163 (59 %) and 1,416 (12.7 %) have no update time at all *(raw, rule R44)*, so "freshness" cannot be compared across publishers.
- **Double counting.** One dollar can appear as the donor's disbursement, as the fund's incoming money (transaction types 1 and 11 are 38,495 rows, 11.8 % of all transactions *(final)*, confirmed via E9) and as the implementer's expenditure. 17 % of transactions (57,342) carry a link to an upstream provider activity *(raw)*. At least **4.6 %** of USD disbursement transactions go to another publisher that is itself in the file *(raw, lower bound — only matches on organisation identifier are detected; E8)*. **Summing across publishers overstates total aid.**
- **Commitments are not payments.** USD commitments are several times USD disbursements *(profiling, anomaly A18)*; they cover multi-year plans and must never be added to disbursements (our rule R4 in Task 4).

### 2.3 Missing and uneven periods
| Evidence *(raw)* | Consequence |
|---|---|
| Publishers with at least one dated transaction: 19 in 2005 → 29 in 2010 → 93 in 2015 → **159 in 2019** → 119 in 2025 → 85 in 2026 | Rising totals before 2019 partly reflect **more organisations starting to publish**, not more aid. The fall after 2019 may be organisations stopping or leaving their old activities unupdated. Trend charts (C1, C9) cannot separate real change from reporting change. |
| Transactions per year: 159 (2005), 1,103 (2010), 10,755 (2015), 37,875 (2020), **23,209 (2021)**, 38,430 (2024), 35,285 (2025), 19,581 (2026) | The 2020 jump and 2021 drop are unexplained by the data; E2 shows which publishers cause it. Do not attribute it to an event without evidence. |
| File generated 2026-12-04 | 2026 is incomplete (partial year, late reporting). All year charts stop at 2025; recent years are still likely under-reported. |
| 852 transactions are dated before 1990 or after the file date, 11 activity dates are placeholders (1900-01-01, 9999-12-31) *(final, R40/R41)* | These rows are flagged and excluded from time analysis, not corrected. |

### 2.4 Coding and format changes over time
- **Mixed standards in one file.** The file declares IATI 2.03, yet 1,242 transactions (all from the OPEC Fund) still use IATI 1.x letter codes `D` and `C` *(rule R10)*. We mapped D→3 (disbursement) and C→2 (commitment); the C mapping is an **assumption**.
- **Same meaning, different spelling.** Hierarchy `01`/`02` (178 rows, R13), humanitarian `true/false` instead of 1/0 (4,963 rows, R15), roles and date types written as words (R11, R12), lower-case `gbp` and the typo `USS` (R16). Each was normalised by a documented rule.
- **Flags introduced later are mostly empty.** The humanitarian flag is missing on about 93 % of 2010 transactions, 82 % in 2016, **90 % in 2020**, 82 % in 2024 and 63 % in 2026 *(raw; E5)*. The share improves, but any "humanitarian share by year" (C9) mixes real change with change in who bothers to flag. We therefore show the unclassified share instead of counting it as development aid.
- **Newer transaction types may appear only in recent years** (check E6 for the first year of each type, e.g. incoming commitment 11): if so, comparisons of commitments by year across the whole period mix different definitions.
- **Organisation identity drifts.** 1,942 alternative spellings were folded into canonical organisation names (R70), and 313 name spellings map to 295 identifiers *(profiling)*. Mergers such as the 2020 merger of the UK's DFID into FCDO (public record) mean one donor can appear under two identifiers across years; our canonical name hides this, so **donor-over-time comparisons need manual checking**.
- **Language.** 1,575 title narratives are not in English (e.g. German; 336 activities tagged `de`) and 919 activities carry no language tag *(raw)*. Our "first narrative only" rule (S1) may keep a non-English title.

### 2.5 Money-specific limits
- **Mixed currencies and no FX table.** Only **about 44 %** of disbursement transactions are in USD *(raw, blank currency inherited from the activity default, rule R30; E4)*. The rest are SEK, GBP, NOK, EUR, KRW and others; raw native totals for disbursements include ≈13.6 billion SEK, ≈7.9 billion GBP, ≈4.0 billion NOK and ≈2.2 billion EUR *(raw, before de-duplication)*. Every money chart (Tasks 4, 5, 7) uses **USD rows only**, so **all totals are lower bounds** and are biased **against** the UK, Sweden, Norway and EU institutions.
- **Extreme values.** 13 transactions exceed 10¹⁰ in native units (Korean won) and 100 amounts are flagged statistical outliers (rule R33). They are kept and flagged, not removed; Q14 shows how much they move annual totals.
- **Reversals and rounding.** 28,244 negative amounts are kept as corrections (R32); 10,629 amounts were rounded to cents (R31).
- **Percent splits.** 12 sector or region percentages outside 0–100 were set to NULL (R34) and our sector queries split such activities equally — an assumption that can mis-assign money between sectors.

### 2.6 Geographic limits
- Of 34,017 locations, 13,883 have no precision code and only 19,808 have coordinates; **only 8,074 coordinates fall inside Pakistan** *(raw, R52)*. 29 coordinates were invalid (e.g. latitude 106.9, a longitude/latitude swap) and were nulled (R50). C6 therefore shows *where projects chose to be mapped*, not where money was spent.
- 16,446 locations are marked approximate and 3,688 exact (code 1 vs 2). Province or district totals would rest on very uneven location quality. No population or poverty denominators are in the data.

### 2.7 Limits created by our own choices (honest list)
| Choice | Effect | Alternative not taken |
|---|---|---|
| USD only (R30: no FX conversion) | Totals understated; non-USD publishers under-represented | Add a documented FX table (e.g. annual average rates) |
| Keep and flag instead of delete (R32, R33, R40, R84) | Analyses must filter flags correctly; a forgotten filter gives wrong totals | Delete suspect rows (loses information) |
| Latest-updated duplicate wins (R60) | Where copies differ (13 groups differ in status) we trust the newest, which may be wrong | Keep both versions with a version column |
| First narrative / first sector only inside transactions (S1/S2) | Multi-language or multi-sector transaction detail is lost | Store all narratives and sectors |
| `is_pakistan_scope` rule order | An activity with weak evidence (title only) counts as Pakistan | Use confidence levels in every query |
| Summary table and triggers (Tasks 5–6) | The summary can only be as correct as its triggers; it ignores date and currency filters used elsewhere | Query the fact table directly |

## 3. Privacy, licence and ethical use

### 3.1 Personal data
- The raw file contains **11,196 contact blocks**: 9,841 with an e-mail address, 6,582 with a telephone number and 3,263 with a person's name *(raw)*. **We deliberately did not load any of it** (shredder rule S3, ETL rule R90 — data minimisation: no business question needs a named person). E12 proves the final database schema has no dedicated e-mail/phone/person columns.
- **Textual PII Leak (E13):** While structural checks (E12) passed, query E13 revealed that **130 activities** contain email addresses embedded inside their free-text descriptions (e.g., "Contact us at info@donor.org"). While the IATI Registry is public open data, this poses a privacy risk. In a production environment, we would implement a regex text-masking function during the ETL phase to redact this PII. For this project, we document its presence and restrict data usage to analytical aggregation only.
- Participating-organisation and receiver names may occasionally be individuals (small grantees, consultants). We store only what publishers already made public and never link organisations to individuals.
- **Repository hygiene:** do not commit the raw XML or the shredded CSVs (they contain the contact blocks or derived text) — `_gitignore` already excludes them. Commit code, schema, aggregate outputs and charts only.

### 3.2 Licence and attribution
- The XML carries only `version` and `generated-datetime`; **no explicit licence element**. IATI data is licensed per publisher through the IATI Registry, commonly with open licences. For example, major publishers like FCDO and USAID typically use **Creative Commons Attribution 4.0 International (CC BY 4.0)**, which requires attribution but allows sharing and adaptation.
- Required statement for the report and slides: *"Contains data published to the IATI Registry by the listed organisations under their respective open licences; downloaded on 2026-12-05 from the IATI Datastore API (filtered for recipient_country=PK). Analysis by Group 04. No endorsement by IATI or any publisher is implied."*
- Academic use only. If any result were published, each publisher's licence would need checking for attribution or share-alike conditions.

### 3.3 Ethical use of results
| Risk | Why it matters here | What we did / recommend |
|---|---|---|
| **Unfair blame** | Delivery rates and "stalled project" lists (Q3, Q9, C4) depend on reporting practice, so a well-reporting donor can look worse. | Present them as *reporting patterns*, not performance; never name a publisher as "failing". |
| **Naming small organisations** | Receiver names can be local NGOs with few staff. | Aggregate; rank only large publishers (top 10). |
| **Location sensitivity** | Project sites in conflict-affected or minority areas can endanger staff or communities if mapped precisely. | C6 uses coordinates the publishers already released, without labels, organisation names or beneficiaries; do not publish higher-resolution maps or site lists. |
| **Health and humanitarian sectors** | Polio, floods and displacement projects touch vulnerable groups. | Only sector totals; no individual-level or case data exist or were loaded. |
| **False precision** | Dollar totals look exact but are lower bounds with double counting. | Always state "USD only, reporting organisations, lower bound" under every chart (done in footers). |
| **Legal advice** | Data-protection duties depend on jurisdiction. | We are not lawyers; this is a data-minimisation approach, not legal clearance. |

## 4. What this data does NOT support
| Tempting claim | Why the data cannot support it | What can be said instead |
|---|---|---|
| "Pakistan received X billion dollars of aid" | Voluntary reporting, missing non-IATI donors, double counting, USD-only filter | "Reporting organisations disclosed at least X million USD of disbursements in these rows." |
| "Donor A gives more than donor B" | Publishers differ in currency, coverage and completeness; JICA and Chinese lenders are barely or not present | "Publisher A reports more USD disbursement than publisher B." |
| "Aid rose/fell because of an event (e.g. the 2022 floods)" | Number of publishers changes every year; correlation only; 2020 spike unexplained | "Reported disbursements rose in year Y; the number of reporting organisations also changed." |
| "Aid improved outcomes" | Results (18,371) were not loaded and are self-reported; no outcome or counterfactual data | Nothing about impact. |
| "District X gets more per person than district Y" | about 42 % of locations lack coordinates and only about 24 % have a valid Pakistan coordinate, no population data, locations show where projects are *mapped* | "Reported project sites cluster in …" |
| "Project P is stalled / failed" | Missing payments can mean missing reporting | "No payment was reported for N months." |
| "How much was humanitarian vs development" | 63–93 % of transactions have no flag | Report the unclassified share beside any ratio. |
| Forecasts of future aid | Series is affected by changing publisher mix; 2026 incomplete | Description of past reporting only. |
| Anything about individuals | Personal data deliberately excluded | — |

## 5. How these limits touch our own results
| Result | Main limit | Direction of bias |
|---|---|---|
| Q1/C2 top publishers | USD-only, publisher ≠ donor, pass-through | Over-states pass-through publishers; under-states UK, Sweden, EU |
| Q2/C1 yearly trend | Growing/shrinking publisher base; incomplete recent years | Early years too low; last year too low |
| Q3 stalled projects | Missing reporting looks like stalling | Over-states stalling |
| Q4/C3 sectors | Equal split where percentage missing | Mixed |
| Q9/C4/C8 delivery | Reporting practice, commitments in other currencies | Mixed |
| Q10 time to first payment | Start dates often missing/planned | Mixed |
| Q11/C6 geography | only 8,074 of 34,017 locations (about 24 %) have a valid coordinate inside Pakistan | Under-states coverage in areas never geocoded |
| Q13/C9 humanitarian | Flag mostly empty | Understates humanitarian share |

**5.1 Surprising Observations:**
What we found most surprising during the exploratory analysis (Task 7) was the severe lack of classification in the data: 91% of all funding is entirely unclassified by donors regarding whether it is humanitarian or development aid. Additionally, the data quality chart (C5) revealed that 42% of project sites are missing usable coordinates. This means that any geographic map of aid in Pakistan based on this dataset is heavily biased and fails to represent a significant portion of actual projects.

## 6. Recommendations (what a next iteration would do)
1. Add an exchange-rate table (annual averages, documented source) and report both USD-only and converted totals.
2. Add a `publisher_year_status` table (publisher × year with any transaction) and show it under every time chart.
3. Resolve donor identity chains (provider-activity-id) to remove double counting, and keep a `chain_depth` column.
4. Load `results`, `document-link` and `planned-disbursement` if outcome or forecast questions become necessary — after a privacy review.
5. Obtain publisher-level licence text from the Registry API and store it in a `licence` table.
6. Implement an automated regex scrubber in the ETL pipeline to mask email addresses found in free-text descriptions (remediating the E13 finding).

## 7. Evidence map (for the viva)
| Section | Evidence source |
|---|---|
| 2.1–2.6 raw numbers | streaming scan of the XML (reproducible: `profile.py` Part A, plus the scan in the Task 8 working notes); `profiling_report.md` |
| 2.1–2.7 final numbers | `12_eval_evidence.sql` E1–E14; `transformation_rules.md` R01–R91 |
| 3.1 | E12, E13, E14, `00_xml_to_csv.py` rule S3 |
| 4–5 | Tasks 4 and 7 (`query_catalogue.md`, `charts/finding_notes.md`) |