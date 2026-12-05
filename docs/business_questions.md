# Business Questions — IATI Aid Activities, Pakistan

Client (Section 1 of the brief): a **non-technical decision-maker** who needs to understand foreign-aid activity in Pakistan. Each question names the person who would ask it, why they care, the tables that can answer it, and an honest caveat on what the data can/cannot support.

| # | Business question | Stakeholder who asks it | Decision it informs | Tables | Caveat (from profiling) |
|---|---|---|---|---|---|

| **BQ2** | Which sectors (health, education, governance…) receive the largest disbursements, and which have commitments far above disbursements? | **Planning Commission / provincial P&D analyst** | Where to ask donors to speed up or reallocate | transaction, sector, activity | Sector shares are percentages per activity (216 groups do not sum to 100); vocabulary mix (1, 2, 98, 99). |

| **BQ3** | What share of committed money is actually disbursed, per donor and per activity status (delivery rate)? | **Country programme manager at a donor agency / NGO finance director** | Early warning for stalled projects (e.g. status "Closed" with unspent commitment) | activity, transaction | Commitment (type 2/11) vs disbursement (3) must be matched at activity level; 963 activities have no transactions; 372 closed activities lack an end date. |

| **BQ6** | How large is the humanitarian share of aid, and how did it spike around crises (e.g. the 2022 floods)? | **UN humanitarian coordinator / OCHA analyst** | Planning response funding; comparing development vs relief | activity, transaction | `humanitarian` flag blank for 64 % of activities and 83 % of transactions; spelling variants (true/1). |
| **BQ7** | Which activities form parent–child chains (programme → project → component) and how much money sits at each level? | **Programme evaluator at a multilateral bank** | Avoid double counting when totals are summed across hierarchy levels | activity, related_activity | 50,374 related-activity links; hierarchy coded inconsistently (A06). Drives the recursive CTE in Task 4. |

## What this dataset **cannot** answer (decided now so no chart over-claims later)
- *"How much aid did Pakistan receive in total?"* — IATI is voluntary and double-counts pass-through money (donor → fund → implementer all report the same dollar).
- *"Did aid improve outcomes?"* — only 18,371 self-reported results are present and we deliberately do not load them.
- *"Which district got more per person?"* — no population denominators, sparse coordinates.
