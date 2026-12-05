# Transformation Rules (R01 - R91) — IATI Pakistan ETL

Every rule is implemented once in `sql/03_transform.sql` (functions `fn_*` or the step named in the rule) and measured into `etl_transformation_log`.
`Expected rows` = value from the independent Python re-implementation (`etl/03_reference_counts.py`) on the supplied file. Counts of final-table flags (R33, R40-R42, R50, R52, R70-R85) refer to the **final** tables; the others to staging rows.

| Rule | Problem | Rule applied | Why (fidelity vs cleanliness) | Expected rows |
|---|---|---|---|---:|
| **R01** | Sector names wrapped in +![cdata[ ... ]]+ | Strip the wrapper (fn_clean_text) before the name is stored in ref_sector | Export artefact, not part of the name; leaves 1 clean name per sector code | 3,408 |
| **R02** | Word 'comma' replacing ',' in titles, descriptions, organisation/sector/region names and transaction text | Replace ' ?comma' with ',' unless followed by 'nd' or 's' at a word end (keeps command/commander/commas); applied in fn_clean_text, so organisation keys are built from repaired names | Export artefact; unrepaired it splits one organisation into many spellings and breaks text search. Risk: a genuine standalone 'comma' would also change | 33,954 |
| **R03** | Masked organisation names ('*****') | Treated as missing (NULL); organisation identity falls back to the IATI ref, or the row is rejected (R24) when no ref exists | A mask carries no information and must never become an organisation called '*****' | 196 |
| **R04** | Titles with leading/trailing whitespace (spaces, tabs, newlines) | fn_trim removes ALL surrounding whitespace; inner runs collapse to one space for names | TRIM() alone only removes spaces; whitespace variants would create false duplicates | 510 |
| **R05** | Blank activity title | Replaced by '(untitled)'; the CHECK ck_activity_title forbids empty titles | NOT NULL title keeps lists readable; the raw blank stays in stg_activity | 1 |
| **R06** | Replacement character U+FFFD (encoding damage) in text | Kept as-is and reported; cannot be repaired reliably | Guessing the lost character would invent data (fidelity over cleanliness) | 179 |
| **R10** | Legacy IATI 1.x transaction-type letters (D, C) | Mapped through ref_code_alias: D->3 Disbursement, C->2 Outgoing commitment (assumption for C) | Mixed numeric/letter codes break grouping by type | 1,242 |
| **R11** | Activity-date types written as words (start-actual, end-actual) | Mapped to 1-4 through ref_code_alias | Same meaning as codes 2 and 4 | 50 |
| **R12** | Organisation roles written as words (Funding, Implementing) | Mapped to 1-4 through ref_code_alias | Same meaning as codes 1 and 4 | 81 |
| **R13** | Hierarchy coded '01' / '02' | Leading zero removed (alias) -> 1 / 2 | Same meaning as 1 / 2 | 178 |
| **R14** | Hierarchy '0' (not a valid level) | Set to NULL | Valid levels are 1-5; CHECK ck_activity_hierarchy | 11 |
| **R15** | Humanitarian flag spelled true/false | Mapped to 1/0 (fn_bool); activities and transactions | One boolean spelling | 4,963 |
| **R16** | Default currency 'gbp' (lower case) and 'USS' (typo) | Upper-cased; USS mapped to USD through ref_code_alias (assumption, flagged) | FK to ref_currency needs one spelling per code | 5 |
| **R17** | Tied-status field holds an aid-type code (C01) | Out-of-domain value set to NULL; domain 3/4/5 enforced by CHECK | A wrong-field value is not a tied status | 24 |
| **R18** | Policy significance 3 or 4 (valid values 0-2) | Set to NULL | Out of codelist; CHECK ck_apm_signif | 49 |
| **R19** | Activity scope code 0 (valid 1-8) | Set to NULL | Out of codelist; CHECK ck_activity_scope | 1 |
| **R20** | Location class code 0 (valid 1-4) | Set to NULL | Out of codelist; CHECK ck_loc_class | 7 |
| **R21** | Blank vocabulary on sectors, regions, policy markers | Defaulted to '1' (the IATI default vocabulary) | IATI rule: no vocabulary attribute means vocabulary 1 | 5,667 |
| **R22** | Sector / region / marker rows without a code | Rejected to etl_rejected_row | A coded row without a code cannot be keyed or interpreted | 219 |
| **R23** | Recipient-country rows with invalid code ('GLOBAL', blank) | Rejected to etl_rejected_row (must be 2 letters) | FK to ref_country (ISO 3166 alpha-2) | 22 |
| **R24** | Participating-org rows with no identifiable organisation (no ref, no usable name) | Rejected to etl_rejected_row | A participation link needs an organisation | 80 |
| **R25** | Transaction recipient-country not a 2-letter code | Set to NULL (transaction kept) | The money movement is valid even if its country tag is not | 61 |
| **R26** | Aid / finance / flow codes seen in the data but absent from the standard seed list | Added to the ref_* table with is_standard = 0 (flows labelled UNVERIFIED) | Keep the data; make the non-standard code visible instead of dropping rows | 24 |
| **R27** | Any other row rejected (invalid type/date/amount/currency) | Rejected to etl_rejected_row | Safety net: expected to be 0 on this file | 0 |
| **R30** | Blank currency on transactions and budgets | Inherited from the activity default currency; currency_inherited = 1 | IATI rule: value currency defaults to the activity's; resolvable for every row (0 left unresolved) | 120,853 |
| **R31** | Amounts with sub-cent precision (up to 16 decimals) | Rounded half-up to 2 decimals (DECIMAL(20,2)) | Money is stored in cents; maximum error 0.005 per row (immaterial) | 10,629 |
| **R32** | Negative amounts (transactions and budgets) | Kept unchanged | Reversals and corrections are real events; deleting them would overstate totals | 28,244 |
| **R33** | Extreme amounts (e.g. KRW/NZD scale) distort aggregates | Flag is_amount_outlier = 1 when log10(|amount|) exceeds the currency mean by more than 3 standard deviations (currencies with >= 50 rows); row kept | Statistical outliers are flagged, not removed; analysts decide per question (tolerance +/-3 rows vs reference) | 100 |
| **R34** | Percentages outside 0-100 (sector -4.5, 104.5; region up to 194.89) | Set to NULL; CHECK 0-100 on all percentage columns | A share above 100 % or below 0 % is impossible | 12 |
| **R40** | Transaction dates before 1990 or after the file date (2026-12-04) | Kept; is_date_suspect = 1 (final rows) | Likely typos (e.g. 1919) but not provably wrong; excluded from time charts instead of deleted | 852 |
| **R41** | Placeholder activity dates (1900-01-01, 9999-12-31) | date_value set to NULL, is_placeholder = 1 | Placeholders are not real dates | 11 |
| **R42** | Budgets with end before start, or placeholder period dates | Kept; is_date_suspect = 1 (CHECK allows end < start only when flagged) | Fidelity: the amount may still be right | 66 |
| **R43** | last-updated timestamps with fraction or +00:00 offset | First 19 characters used; offset ignored | All stamps become one DATETIME format (time-zone shift of hours is irrelevant for freshness by year) | 6,450 |
| **R44** | Missing last-updated (all FCDO activities) | Stored as NULL; such a record loses the 'latest wins' tie-break | Cannot invent a date | 1,416 |
| **R50** | Coordinates unparsable or out of range (e.g. latitude 106.9) | latitude and longitude set to NULL, is_coord_suspect = 1; CHECKs on range and on lat/lon pairing | A wrong point is worse than no point; the raw text stays in stg_location | 29 |
| **R51** | Coordinate reference system spelled 4 ways (+1 truncated) | Not stored: all values denote WGS-84 / EPSG:4326 | One implicit CRS; documented | 31 |
| **R52** | Valid coordinates outside the Pakistan bounding box (regional/global activities) | Kept; in_pk_bbox = 0 (generated column) | Out-of-country points are real, not errors | 11,705 |
| **R60** | Repeated iati-identifier (67 identifiers, 196 records) | Latest last_updated wins (ties: more transactions, then higher sequence); losers' children re-pointed to the survivor; loser rows logged in etl_rejected_row | Same project published twice; copies differ (status differs in 13 groups) so the newest is authoritative, but no child data is lost | 129 |
| **R61** | Duplicate transactions (identical in every stored column after cleaning) | Keep one (survivor's copy first); rest to etl_rejected_row | Stricter than a 7-column match: rows differing in aid type, sector, ref etc. are NOT duplicates | 2,999 |
| **R62** | Duplicate activity dates | Keep one per (activity, type, date) | Exact repeats (also created by merging copies) | 400 |
| **R63** | Duplicate organisation roles per activity | Keep one per (activity, organisation, role) | Composite primary key | 1,063 |
| **R64** | Duplicate sector rows per activity | Keep one per (activity, vocabulary, code): survivor's copy first, then first in file; percentages are NOT summed | Summing would invent a number; 63 groups differ in % and are listed in etl_rejected_row | 701 |
| **R65** | Duplicate recipient-country rows | Keep one per (activity, country) | Composite primary key | 109 |
| **R66** | Duplicate recipient-region rows | Keep one per (activity, vocabulary, region) | Composite primary key | 31 |
| **R67** | Duplicate policy-marker rows | Keep one per (activity, vocabulary, marker) | Composite primary key | 561 |
| **R68** | Duplicate related-activity links | Keep one per (activity, related id, type) | Composite primary key | 81 |
| **R69** | Duplicate budget rows (identical in all stored columns) | Keep one | Exact repeats | 2,489 |
| **R70** | Organisations spelled several ways | Most frequent cleaned spelling = canonical_name; every other spelling stored in organisation_alias | No donor counted twice because of a spelling difference | 1,942 |
| **R71** | Organisation refs not in upper case | Identity key = UPPER(trimmed ref) | Case variants of one ref become one organisation | 6,680 |
| **R72** | Organisation reported with conflicting types | Most frequent valid type wins (ties: lowest code) | One type per organisation; conflicting keys counted | 320 |
| **R73** | Organisations without an IATI ref | Identified by cleaned name: key = 'NAME:' + name | Many receivers publish no ref; name is the only identity | 6,114 |
| **R74** | Organisation rows created (all sources) | One row per identity | Informational: size of the organisation table | 9,560 |
| **R80** | Scope: activity names Pakistan as recipient country | scope_basis = 'country' | First rule that matches wins | 6,890 |
| **R81** | Scope: a transaction of the activity names recipient country PK | scope_basis = 'tx_country' | Country only given at transaction level | 1,569 |
| **R82** | Scope: a location inside the Pakistan bounding box | scope_basis = 'location' | Located in Pakistan though no country tag | 748 |
| **R83** | Scope: title mentions Pakistan | scope_basis = 'title' | Weakest evidence; documented as such | 160 |
| **R84** | Scope: no evidence of Pakistan | scope_basis = 'none' (rows kept, flag is_pakistan_scope = 0) | Group decision: keep all and flag | 1,667 |
| **R85** | Related-activity links resolved inside this file | related_activity_id filled when the identifier exists in activity | Enables the recursive hierarchy query; unresolved links keep their identifier | 29,291 |
| **R90** | contact-info elements (personal names, e-mails, phones) | Not extracted (shredder rule S3) | Data minimisation: no personal data is needed for any business question | 11,196 |
| **R91** | Elements not loaded: results (18,371), document-link (28,170), planned-disbursement (4,831) | Out of scope; counted in xml_inventory.csv | Not needed by BQ1-BQ7; avoids an unreviewed 70-column load | 51,372 |

**Tolerances:** R33 ±3 (floating-point boundary), R71/R73/R74 ±5 (Unicode upper-casing differs slightly between Python and MySQL), everything else must match exactly.
