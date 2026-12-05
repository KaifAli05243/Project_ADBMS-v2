#!/usr/bin/env python3
"""
profile.py -- Task 1 profiler for the IATI Pakistan dataset.   (read-only; changes nothing)

Part A  RAW XML inventory      : file size, root attrs, every element path with count and attribute names
Part B  Shredded-CSV profiling : rows, declared/inferred type, NULL %, distinct, min/max, top-20 categorical
Part C  Anomaly summary        : same checks as profile.sql section P6 (cross-check of the SQL results)

Usage
  python profile.py  IATI_Dataset_-_Pakistan.xml  csv_out  profile_out
     arg1 raw XML   arg2 folder produced by etl/00_xml_to_csv.py   arg3 output folder
Requires: Python 3.9+, pandas, tabulate   (pip install pandas tabulate).   Part A streams the XML (low memory; ~1 minute for 294 MB).
Outputs (in profile_out/): xml_inventory.csv, column_profile.csv, top20_<table>_<col>.csv,
                           anomalies.csv, profile_summary.md
"""
import os
import sys
import collections
import xml.etree.ElementTree as ET
import pandas as pd

TOP20_COLS = {
    "raw_activity": ["activity_status_code", "hierarchy", "humanitarian", "default_currency",
                     "reporting_org_type", "reporting_org_name", "collaboration_type_code",
                     "default_aid_type_code", "default_flow_type_code",
                     "default_finance_type_code", "default_tied_status_code"],
    "raw_transaction": ["tx_type_code", "value_currency", "finance_type_code", "aid_type_code"],
    "raw_sector": ["vocabulary", "sector_code"],
    "raw_recipient_country": ["country_code"],
    "raw_participating_org": ["org_role", "org_type"],
    "raw_activity_date": ["date_type"],
    "raw_budget": ["budget_type", "budget_status"],
    "raw_location": ["exactness_code", "point_srs", "admin_vocab"],
    "raw_policy_marker": ["marker_code", "significance"],
}


# ----------------------------------------------------------------- Part A
def xml_inventory(xml_path, out_dir):
    paths, attrs, stack = collections.Counter(), collections.defaultdict(collections.Counter), []
    n_act, ids = 0, collections.Counter()
    for ev, el in ET.iterparse(xml_path, events=("start", "end")):
        if ev == "start":
            stack.append(el.tag)
            p = "/".join(stack)
            paths[p] += 1
            for a in el.attrib:
                attrs[p][a] += 1
        else:
            if el.tag == "iati-activity":
                n_act += 1
                i = el.find("iati-identifier")
                ids[(i.text or "").strip() if i is not None else ""] += 1
                el.clear()
            stack.pop()
    rows = [{"element_path": p, "count": c,
             "attributes": "; ".join(f"{k}={v}" for k, v in sorted(attrs[p].items()))}
            for p, c in sorted(paths.items())]
    pd.DataFrame(rows).to_csv(os.path.join(out_dir, "xml_inventory.csv"), index=False)
    dup_ids = sum(1 for v in ids.values() if v > 1)
    return {"size_mb": round(os.path.getsize(xml_path) / 1e6, 1), "activities": n_act,
            "distinct_ids": len(ids), "repeated_ids": dup_ids,
            "surplus_rows": sum(v - 1 for v in ids.values() if v > 1),
            "distinct_element_paths": len(paths)}


# ----------------------------------------------------------------- Part B
def profile_tables(csv_dir, out_dir):
    inv, cols_out, tables = [], [], {}
    for f in sorted(os.listdir(csv_dir)):
        if not (f.startswith("raw_") and f.endswith(".csv")):
            continue
        name = f[:-4]
        df = pd.read_csv(os.path.join(csv_dir, f), dtype=str, keep_default_na=False)
        tables[name] = df
        inv.append({"file": f, "rows": len(df), "columns": df.shape[1],
                    "size_mb": round(os.path.getsize(os.path.join(csv_dir, f)) / 1e6, 2)})
        for c in df.columns:
            s = df[c].str.strip()
            nz = s[s != ""]
            num = pd.to_numeric(nz, errors="coerce")
            dt = pd.to_datetime(nz, errors="coerce", format="%Y-%m-%d")
            if len(nz) and num.notna().all():
                inferred = "integer" if (num % 1 == 0).all() else "decimal"
            elif len(nz) and dt.notna().all():
                inferred = "date"
            else:
                inferred = "text"
            cols_out.append({
                "table": name, "column": c, "inferred_type": inferred, "n_rows": len(df),
                "n_blank": int((s == "").sum()), "pct_blank": round(100 * (s == "").mean(), 2),
                "n_distinct": int(nz.nunique()),
                "min": (nz.min() if inferred == "text" else (num.min() if inferred != "date" else dt.min())) if len(nz) else "",
                "max": (nz.max() if inferred == "text" else (num.max() if inferred != "date" else dt.max())) if len(nz) else "",
                "max_len": int(df[c].str.len().max())})
    pd.DataFrame(inv).to_csv(os.path.join(out_dir, "file_inventory.csv"), index=False)
    pd.DataFrame(cols_out).to_csv(os.path.join(out_dir, "column_profile.csv"), index=False)
    for t, cols in TOP20_COLS.items():
        for c in cols:
            s = tables[t][c].str.strip().replace("", "<BLANK>")
            vc = s.value_counts().head(20).rename_axis("value").reset_index(name="n")
            vc["pct"] = (100 * vc["n"] / len(s)).round(2)
            vc.to_csv(os.path.join(out_dir, f"top20_{t}_{c}.csv"), index=False)
    return tables, pd.DataFrame(inv)


# ----------------------------------------------------------------- Part C
def anomalies(T):
    S = lambda s: s.str.strip()
    act, tx, sec = T["raw_activity"], T["raw_transaction"], T["raw_sector"]
    loc, bud, ad, rc = T["raw_location"], T["raw_budget"], T["raw_activity_date"], T["raw_recipient_country"]
    po = T["raw_participating_org"]
    v = pd.to_numeric(S(tx.value_amount), errors="coerce")
    dt = pd.to_datetime(tx.tx_date, errors="coerce")
    ids = S(act.iati_identifier).value_counts()
    key = ["activity_seq", "tx_type_code", "tx_date", "value_amount", "provider_ref",
           "receiver_ref", "tx_description"]
    sec_p = sec.assign(p=pd.to_numeric(S(sec.percentage), errors="coerce"))
    g = sec_p.groupby(["activity_seq", "vocabulary"]).agg(np_=("p", "count"), sm=("p", "sum"))
    g = g[g.np_ > 0]
    pos = S(loc.point_pos)
    pp = pos[pos != ""].str.split(expand=True)
    la, lo = pd.to_numeric(pp[0], errors="coerce"), pd.to_numeric(pp[1], errors="coerce")
    m = tx.merge(act[["activity_seq", "default_currency"]], on="activity_seq")
    pe, ps = pd.to_datetime(bud.period_end, errors="coerce"), pd.to_datetime(bud.period_start, errors="coerce")
    adt = pd.to_datetime(ad.iso_date, errors="coerce")
    closed_no_end = act[(act.activity_status_code == "4") &
                        ~act.activity_seq.isin(ad[ad.date_type == "4"].activity_seq)]
    rows = {
        "A01 activities without transactions": (act.n_transactions == "0").sum(),
        "P3a repeated iati-identifiers": (ids > 1).sum(),
        "P3a surplus rows from repeated ids": (ids[ids > 1] - 1).sum(),
        "P3b exact duplicate transactions (surplus)": tx.duplicated(key).sum(),
        "A02 identifiers with whitespace": (act.iati_identifier != act.iati_identifier.str.strip()).sum(),
        "A03a titles with whitespace": (act.title != act.title.str.strip()).sum(),
        "A03b blank titles": (S(act.title) == "").sum(),
        "A04a 'comma' artefact in titles": act.title.str.contains("comma").sum(),
        "A04b 'comma' artefact in descriptions": act.description_first.str.contains("comma").sum(),
        "A04c 'comma' artefact in sector names": sec.sector_name.str.contains("comma").sum(),
        "A05 cdata wrapper in sector names": sec.sector_name.str.contains(r"\+!\[cdata", regex=True).sum(),
        "A06 hierarchy 01/02": act.hierarchy.isin(["01", "02"]).sum(),
        "A07 humanitarian true/false words": act.humanitarian.isin(["true", "false"]).sum(),
        "A08a legacy letter tx types": (~tx.tx_type_code.str.fullmatch(r"\d+")).sum(),
        "A08b activity-date type not 1-4": (~ad.date_type.isin(list("1234"))).sum(),
        "A08c org role as word": (~po.org_role.str.fullmatch(r"\d+")).sum(),
        "A09a tx currency blank": (S(tx.value_currency) == "").sum(),
        "A09b tx currency blank AND activity default blank": ((S(m.value_currency) == "") & (S(m.default_currency) == "")).sum(),
        "A10a tx_date before 1990": (dt < "1990-01-01").sum(),
        "A10b tx_date after file date (2026-12-04)": (dt > "2026-12-04").sum(),
        "A11a activity_date before 1990": (adt < "1990-01-01").sum(),
        "A11b activity_date year 9999": ad.iso_date.str.startswith("9999").sum(),
        "A12a negative budgets": (pd.to_numeric(S(bud.value_amount), errors="coerce") < 0).sum(),
        "A12b budget end < start": (pe < ps).sum(),
        "A12c budget type blank": (bud.budget_type == "").sum(),
        "A13a location points non-blank": len(pp),
        "A13b latitude outside -90..90": (la.abs() > 90).sum(),
        "A13c points inside Pakistan bbox": ((la.between(23.5, 37.2)) & (lo.between(60.8, 77.9))).sum(),
        "A14 sector groups with % sum != 100": ((g.sm - 100).abs() > 0.5).sum(),
        "A15 activities with no recipient-country=PK": (~act.activity_seq.isin(rc[rc.country_code == "PK"].activity_seq)).sum(),
        "A16 status closed(4) without actual end": len(closed_no_end),
        "A17 tx value > 1e10": (v > 1e10).sum(),
        "tx negative": (v < 0).sum(), "tx zero": (v == 0).sum(),
    }
    return pd.DataFrame({"check": list(rows), "n": [int(x) for x in rows.values()]})


def main():
    if len(sys.argv) < 4:
        print(__doc__)
        sys.exit(1)
    xml_path, csv_dir, out_dir = sys.argv[1:4]
    os.makedirs(out_dir, exist_ok=True)
    print("Part A: scanning XML ...")
    xi = xml_inventory(xml_path, out_dir)
    print("Part B: profiling CSVs ...")
    T, inv = profile_tables(csv_dir, out_dir)
    print("Part C: anomaly checks ...")
    an = anomalies(T)
    an.to_csv(os.path.join(out_dir, "anomalies.csv"), index=False)
    with open(os.path.join(out_dir, "profile_summary.md"), "w", encoding="utf-8") as f:
        f.write("# Profile summary (auto-generated by profile.py)\n\n## XML\n")
        for k, v in xi.items():
            f.write(f"- **{k}**: {v:,}\n" if isinstance(v, int) else f"- **{k}**: {v}\n")
        f.write("\n## Shredded tables\n\n" + inv.to_markdown(index=False) + "\n\n## Anomaly checks\n\n"
                + an.to_markdown(index=False) + "\n")
    print(inv.to_string(index=False))
    print(an.to_string(index=False))
    print("Done ->", out_dir)


if __name__ == "__main__":
    main()
