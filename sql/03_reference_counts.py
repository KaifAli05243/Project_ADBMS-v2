#!/usr/bin/env python3
"""
03_reference_counts.py -- independent re-implementation of sql/03_transform.sql rules in pandas.

PURPOSE  Produce the EXPECTED row counts for every table / rule so that the MySQL run can be checked
         (same idea as profile.py for Task 1).  This script does NOT load MySQL and is NOT the ETL.
USAGE    python 03_reference_counts.py  csv_out  out_folder
OUTPUT   out_folder/expected_counts.json   (flat dict used to fill 03_verify.sql / transformation_log)
Rules mirrored: see docs/transformation_rules.md  (R01 ... R91).
"""
import sys, os, re, json, unicodedata
from decimal import Decimal, ROUND_HALF_UP
import numpy as np
import pandas as pd

FILE_DATE = pd.Timestamp("2026-12-04")
OUTLIER_Z = 3.0

CSV = sys.argv[1] if len(sys.argv) > 1 else "csv_out"
OUT = sys.argv[2] if len(sys.argv) > 2 else "."


def rd(n):
    df = pd.read_csv(os.path.join(CSV, n + ".csv"), dtype=str, keep_default_na=False)
    df.insert(0, "stg_row_id", np.arange(1, len(df) + 1))
    return df


# ------------------------------------------------------------------ helper functions (= SQL fn_* functions)
def trim(s):            # fn_trim : all leading/trailing whitespace
    return s.str.strip()


def nz(s):              # fn_nz
    t = trim(s)
    return t.where(t != "", None)


def clean_text(s):      # fn_clean_text
    t = trim(s)
    t = t.str.replace(r"(?s)^\+!\[cdata\[(.*)\]\]\+$", r"\1", regex=True)
    t = t.str.replace(r" ?comma(?!nd|s\b)", ",", regex=True)
    t = trim(t)
    return t.where(t != "", None)


def clean_name(s):      # fn_clean_name
    t = clean_text(s)
    t = t.str.replace(r"\s+", " ", regex=True).str.strip()
    t = t.where(~t.fillna("").str.fullmatch(r"\*+"), None)
    return t.where(t.fillna("") != "", None)


ALIAS = {
    "transaction_type": {"D": "3", "C": "2", "E": "4", "IF": "1", "IR": "5", "LR": "6", "R": "7"},
    "activity_date_type": {"start-actual": "2", "end-actual": "4", "start-planned": "1", "end-planned": "3"},
    "organisation_role": {"funding": "1", "accountable": "2", "extending": "3", "implementing": "4"},
    "boolean": {"true": "1", "false": "0"},
    "hierarchy": {"01": "1", "02": "2", "0": None},
    "currency": {"USS": "USD"},
    "tied_status": {"C01": None},
}


def alias(lst, v):      # fn_alias : case-insensitive lookup (ai_ci collation)
    m = ALIAS[lst]
    out = []
    for x in v:
        if x is None or (isinstance(x, float) and np.isnan(x)):
            out.append(None)
            continue
        k = x if lst == "currency" else x.lower() if lst in ("organisation_role", "boolean", "activity_date_type", "transaction_type") else x
        k2 = {kk.lower(): vv for kk, vv in m.items()}.get(x.lower(), "__none__")
        out.append(x if k2 == "__none__" else k2)
    return pd.Series(out, index=v.index, dtype=object)


def code(lst, s, lo, hi):   # fn_code
    v = nz(s)
    if lst:
        v = alias(lst, v)
    n = pd.to_numeric(v.where(v.fillna("").str.fullmatch(r"[0-9]{1,5}"), None), errors="coerce")
    return n.where((n >= lo) & (n <= hi))


def boolean(s):         # fn_bool
    v = alias("boolean", nz(s))
    return v.map({"1": 1, "0": 0})


def cur(s):             # fn_cur
    v = nz(s).str.upper()
    v = alias("currency", v)
    return v.where(v.fillna("").str.fullmatch(r"[A-Z]{3}"), None)


def ccode(s):           # fn_ccode
    v = nz(s).str.upper()
    return v.where(v.fillna("").str.fullmatch(r"[A-Z]{2}"), None)


def aid(s):
    v = nz(s).str.upper()
    return v.where(v.fillna("").str.fullmatch(r"[A-Z0-9]{1,10}"), None)


def fdate(s):           # fn_date
    v = nz(s)
    ok = v.fillna("").str.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
    d = pd.to_datetime(v.where(ok), format="%Y-%m-%d", errors="coerce")
    return d.where(d.dt.year >= 1000)


def fdt(s):             # fn_dt
    v = nz(s)
    d = fdate(v.str[:10])
    full = v.fillna("").str.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}:[0-9]{2}.*")
    t = pd.to_datetime(v.str[:19].str.replace("T", " "), format="%Y-%m-%d %H:%M:%S", errors="coerce")
    return t.where(full & t.notna(), d)


NUM = r"-?([0-9]+(\.[0-9]*)?|\.[0-9]+)"


def num(s):             # fn_num
    v = s.str.replace(r"\s", "", regex=True)
    return pd.to_numeric(v.where(v.str.fullmatch(NUM), None), errors="coerce")


def pct(s):             # fn_pct
    n = num(s)
    return n.where((n >= 0) & (n <= 100))


def round2(s):
    return s.map(lambda x: np.nan if pd.isna(x) else float(Decimal(repr(x)).quantize(Decimal("0.01"), ROUND_HALF_UP)))


def fold(x):            # approximation of utf8mb4_0900_ai_ci key comparison
    if x is None or (isinstance(x, float) and np.isnan(x)):
        return None
    return "".join(c for c in unicodedata.normalize("NFKD", str(x)) if not unicodedata.combining(c)).casefold()


def org_key(ref, name):  # fn_org_key
    r = nz(ref).str.upper()
    n = clean_name(name)
    return pd.Series(np.where(r.notna(), r, np.where(n.notna(), "NAME:" + n.fillna("").str[:150], None)), index=ref.index, dtype=object)


# ------------------------------------------------------------------ load
act, adt, po, sec = rd("raw_activity"), rd("raw_activity_date"), rd("raw_participating_org"), rd("raw_sector")
rc, rr, tx = rd("raw_recipient_country"), rd("raw_recipient_region"), rd("raw_transaction")
bud, loc, rel, pm = rd("raw_budget"), rd("raw_location"), rd("raw_related_activity"), rd("raw_policy_marker")
R = {}

# ------------------------------------------------------------------ activities
act["id_norm"] = nz(act.iati_identifier).fillna("NO-ID-" + act.activity_seq)
act["lu"] = fdt(act.last_updated_datetime)
act["n_tx"] = act.n_transactions.astype(int)
act = act.sort_values(["id_norm", "lu", "n_tx", "activity_seq"], ascending=[True, False, False, False], na_position="last")
act["rn"] = act.groupby("id_norm").cumcount() + 1
winner = act[act.rn == 1][["id_norm", "activity_seq"]].rename(columns={"activity_seq": "winner_seq"})
act = act.merge(winner, on="id_norm").sort_values("activity_seq").reset_index(drop=True)
w_sorted = sorted(act[act.rn == 1].activity_seq.astype(int))
amap = {s: i + 1 for i, s in enumerate(w_sorted)}
act["activity_id"] = act.winner_seq.astype(int).map(amap)
seq2id = dict(zip(act.activity_seq.astype(int), act.activity_id))
seq2win = dict(zip(act.activity_seq.astype(int), act.activity_seq.astype(int) == act.winner_seq.astype(int)))
R["activity_final"] = int((act.rn == 1).sum())
R["R60_activity_dup_merged"] = int((act.rn > 1).sum())
R["activity_groups_with_dups"] = int(act[act.rn > 1].id_norm.nunique())


def attach(df):
    df["activity_id"] = df.activity_seq.astype(int).map(seq2id)
    df["is_winner"] = df.activity_seq.astype(int).map(seq2win)
    return df


# ------------------------------------------------------------------ organisations
src = []
for ref, name, ty, pub, df in [
        ("reporting_org_ref", "reporting_org_name", "reporting_org_type", 1, act),
        ("org_ref", "org_name", "org_type", 0, po),
        ("provider_ref", "provider_name", "provider_type", 0, tx),
        ("receiver_ref", "receiver_name", "receiver_type", 0, tx)]:
    o = pd.DataFrame({"key": org_key(df[ref], df[name]), "name": clean_name(df[name]), "type": nz(df[ty]), "ref": nz(df[ref]).str.upper(), "pub": pub})
    src.append(o[o.key.notna()])
src = pd.concat(src, ignore_index=True)
R["org_final"] = int(src.key.nunique())
R["org_name_keyed"] = int(src[src.ref.isna()].key.nunique())
nm = src[src.name.notna()]
R["R70_alias"] = int(nm.drop_duplicates(["key", "name"]).shape[0] - nm.key.nunique())
raw_refs = pd.concat([nz(df[c]) for c, df in [("reporting_org_ref", act), ("org_ref", po), ("provider_ref", tx), ("receiver_ref", tx)]])
R["R71_ref_upper_rows"] = int((raw_refs.dropna() != raw_refs.dropna().str.upper()).sum())
valid_types = {10, 11, 15, 21, 22, 23, 24, 30, 40, 60, 70, 71, 72, 73, 80, 90}
st = src[src.type.fillna("").str.fullmatch(r"[0-9]{1,3}")].copy()
st["t"] = st.type.astype(int)
st = st[st.t.isin(valid_types)]
R["R72_org_type_conflicts"] = int((st.groupby("key").t.nunique() > 1).sum())
orgkey = {k: i + 1 for i, k in enumerate(sorted(src.key.unique()))}

# ------------------------------------------------------------------ simple child tables with dedupe
rej = {}  # (table, reason) -> count


def dedupe(df, keycols, table, invalid_masks, reasons_by_mask):
    """returns kept dataframe; records rejects"""
    df = df.copy()
    df["_reason"] = None
    for mask, reason in zip(invalid_masks, reasons_by_mask):
        df.loc[mask & df._reason.isna(), "_reason"] = reason
    ok = df._reason.isna()
    d = df[ok].sort_values(["is_winner", "stg_row_id"], ascending=[False, True])
    dup = d.duplicated(keycols, keep="first")
    df.loc[d.index[dup], "_reason"] = "duplicate"
    for r, n in df._reason.value_counts().items():
        rej[(table, r)] = int(n)
    return df[df._reason.isna()]


# activity_date
adt = attach(adt)
adt["type_code"] = code("activity_date_type", adt.date_type, 1, 4)
adt["raw_date"] = nz(adt.iso_date)
d0 = fdate(adt.iso_date)
adt["placeholder"] = d0.isna() | d0.dt.year.isin([1900, 9999])
k = dedupe(adt, ["activity_id", "type_code", "raw_date"], "stg_activity_date", [adt.type_code.isna()], ["invalid type code"])
R["activity_date_final"] = len(k)
R["R41_adate_placeholder"] = int(k.placeholder.sum())

# activity_org
po = attach(po)
po["org_key"] = org_key(po.org_ref, po.org_name)
po["role"] = code("organisation_role", po.org_role, 1, 4)
k = dedupe(po, ["activity_id", "org_key", "role"], "stg_participating_org", [po.role.isna(), po.org_key.isna()], ["invalid role", "no organisation identity"])
R["activity_org_final"] = len(k)

# sector
sec = attach(sec)
sec["vocab"] = nz(sec.vocabulary).fillna("1").str[:5]
sec["code"] = nz(sec.sector_code).str[:100]
sec["pct"] = pct(sec.percentage)
sec["fv"] = sec.vocab.map(fold)
sec["fc"] = sec.code.map(fold)
k = dedupe(sec, ["activity_id", "fv", "fc"], "stg_sector", [sec.code.isna()], ["missing code"])
R["activity_sector_final"] = len(k)
R["ref_sector"] = int(sec[sec.code.notna()][["fv", "fc"]].drop_duplicates().shape[0])

# recipient country
rc = attach(rc)
rc["cc"] = ccode(rc.country_code)
k = dedupe(rc, ["activity_id", "cc"], "stg_recipient_country", [rc.cc.isna()], ["invalid code"])
R["activity_country_final"] = len(k)

# region
rr = attach(rr)
rr["vocab"] = nz(rr.vocabulary).fillna("1").str[:5]
rr["code"] = nz(rr.region_code).str[:40]
rr["fv"] = rr.vocab.map(fold)
rr["fc"] = rr.code.map(fold)
k = dedupe(rr, ["activity_id", "fv", "fc"], "stg_recipient_region", [rr.code.isna()], ["missing code"])
R["activity_region_final"] = len(k)
R["ref_region"] = int(rr[rr.code.notna()][["fv", "fc"]].drop_duplicates().shape[0])

# policy marker
pm = attach(pm)
pm["vocab"] = nz(pm.vocabulary).fillna("1").str[:5]
pm["code"] = nz(pm.marker_code).str[:120]
pm["fv"] = pm.vocab.map(fold)
pm["fc"] = pm.code.map(fold)
k = dedupe(pm, ["activity_id", "fv", "fc"], "stg_policy_marker", [pm.code.isna()], ["missing code"])
R["activity_policy_marker_final"] = len(k)
R["ref_policy_marker"] = int(pm[pm.code.notna()][["fv", "fc"]].drop_duplicates().shape[0])

# related activity
rel = attach(rel)
rel["related"] = nz(rel.related_ref).str[:150]
rel["rtype"] = code("", rel.related_type, 1, 5)
k = dedupe(rel, ["activity_id", "related", "rtype"], "stg_related_activity", [rel.related.isna() | rel.rtype.isna()], ["invalid link"])
R["activity_relation_final"] = len(k)
ids = set(act[act.rn == 1].id_norm)
R["R85_related_resolved"] = int(k.related.isin(ids).sum())

# budget
bud = attach(bud)
bud = bud.merge(act[["activity_seq", "default_currency"]].assign(activity_seq=lambda d: d.activity_seq.astype(str)), on="activity_seq", how="left", suffixes=("", "_a"))
bud["ps"], bud["pe"] = fdate(bud.period_start), fdate(bud.period_end)
bud["amt_raw"] = num(bud.value_amount)
bud["amt"] = round2(bud.amt_raw)
cown = cur(bud.value_currency)
bud["cur"] = cown.where(cown.notna(), cur(bud.default_currency))
bud["bt"], bud["bs"] = code("", bud.budget_type, 1, 2), code("", bud.budget_status, 1, 2)
bud["vd"] = fdate(bud.value_date)
bud["suspect"] = (bud.pe < bud.ps) | bud.ps.dt.year.isin([1900, 9999]) | bud.pe.dt.year.isin([1900, 9999])
k = dedupe(bud, ["activity_id", "bt", "bs", "ps", "pe", "amt", "cur", "vd"], "stg_budget",
           [bud.ps.isna() | bud.pe.isna(), bud.amt.isna()], ["invalid period", "invalid amount"])
R["activity_budget_final"] = len(k)
R["R42_budget_suspect"] = int(k.suspect.sum())
R["R30_budget_cur_inherited"] = int((cown.isna()).sum())
R["R31_budget_rounded"] = int((bud.amt_raw.notna() & (np.abs(bud.amt_raw - bud.amt) > 1e-9)).sum())
R["R32_budget_negative"] = int((bud.amt_raw < 0).sum())

# ------------------------------------------------------------------ locations
loc = attach(loc)
pos = trim(loc.point_pos).str.replace(r"\s+", " ", regex=True)
ok = pos.str.fullmatch(NUM + " " + NUM)
la = pd.to_numeric(pos.where(ok).str.split(" ").str[0], errors="coerce")
lo = pd.to_numeric(pos.where(ok).str.split(" ").str[1], errors="coerce")
good = ok & la.abs().le(90) & lo.abs().le(180)
loc["lat"], loc["lon"] = la.where(good), lo.where(good)
loc["suspect"] = (pos != "") & ~good
loc["in_bbox"] = loc.lat.between(23.5, 37.2) & loc.lon.between(60.8, 77.9)
R["activity_location_final"] = len(loc)
R["R50_coord_suspect"] = int(loc.suspect.sum())
R["R52_coord_outside_pk"] = int((loc.lat.notna() & ~loc.in_bbox).sum())
R["R51_srs_variants"] = int(((loc.point_srs.str.strip() != "") & (loc.point_srs.str.strip() != "http://www.opengis.net/def/crs/EPSG/0/4326")).sum())
R["R20_location_class0"] = int((nz(loc.location_class_code) == "0").sum())

# ------------------------------------------------------------------ transactions
tx = attach(tx)
tx = tx.merge(act[["activity_seq", "default_currency"]].assign(activity_seq=lambda d: d.activity_seq.astype(str)), on="activity_seq", how="left", suffixes=("", "_a"))
tx["type_code"] = code("transaction_type", tx.tx_type_code, 1, 13)
tx["tdate"] = fdate(tx.tx_date)
tx["amt_raw"] = num(tx.value_amount)
tx["amt"] = round2(tx.amt_raw)
cown = cur(tx.value_currency)
tx["cur"] = cown.where(cown.notna(), cur(tx.default_currency))
tx["pk"], tx["rk"] = org_key(tx.provider_ref, tx.provider_name), org_key(tx.receiver_ref, tx.receiver_name)
tx["descr"] = clean_text(tx.tx_description)
tx["tref"] = nz(tx.tx_ref).str[:255]
tx["aidc"] = aid(tx.aid_type_code)
tx["fin"] = code("", tx.finance_type_code, 0, 65535)
tx["flow"] = code("", tx.flow_type_code, 0, 65535)
tx["tied"] = code("tied_status", tx.tied_status_code, 3, 5)
tx["chan"] = code("", tx.disbursement_channel_code, 1, 4)
tx["sec"] = nz(tx.sector_code).str[:100]
tx["cty"] = ccode(tx.recipient_country_code)
tx["hum"] = boolean(tx.humanitarian)
tx["pact"] = nz(tx.provider_activity_id).str[:100]
tx["ract"] = nz(tx.receiver_activity_id).str[:160]
tx["vd"] = fdate(tx.value_date)
tx["dsus"] = (tx.tdate < pd.Timestamp("1990-01-01")) | (tx.tdate > FILE_DATE)
key = ["activity_id", "type_code", "tdate", "amt", "cur", "pk", "rk", "pact", "ract", "descr", "tref", "aidc", "fin", "flow", "tied", "chan", "sec", "cty", "hum", "vd"]
k = dedupe(tx, key, "stg_transaction",
           [tx.type_code.isna(), tx.tdate.isna(), tx.amt_raw.isna(), tx.cur.isna()],
           ["invalid type", "invalid date", "invalid amount", "no currency"])
R["aid_transaction_final"] = len(k)
R["R40_tx_date_suspect"] = int(k.dsus.sum())
kk = k[k.amt != 0].copy()
kk["lg"] = np.log10(kk.amt.abs())
g = kk.groupby("cur").lg.agg(["mean", "std", "count"])
g = g[g["count"] >= 50]
kk = kk.join(g, on="cur", rsuffix="_g").dropna(subset=["mean"])
R["R33_outliers"] = int((kk.lg > kk["mean"] + OUTLIER_Z * kk["std"]).sum())
R["tx_usd_final"] = int((k.cur == "USD").sum())
R["tx_usd_disbursed_sum"] = float(k[(k.cur == "USD") & (k.type_code == 3)].amt.sum())
R["R30_tx_cur_inherited"] = int(cown.isna().sum())
R["R31_tx_rounded"] = int((tx.amt_raw.notna() & (np.abs(tx.amt_raw - tx.amt) > 1e-9)).sum())
R["R32_tx_negative"] = int((tx.amt_raw < 0).sum())
R["R25_tx_country_invalid"] = int((nz(tx.recipient_country_code).notna() & tx.cty.isna()).sum())
R["R17_tied_invalid_tx"] = int((nz(tx.tied_status_code).notna() & tx.tied.isna()).sum())

# ------------------------------------------------------------------ rejects summary
for (t, r), n in sorted(rej.items()):
    R[f"rej::{t}::{r}"] = n
for t in ["stg_activity_date", "stg_participating_org", "stg_sector", "stg_recipient_country", "stg_recipient_region",
          "stg_policy_marker", "stg_related_activity", "stg_budget", "stg_transaction"]:
    R[f"rej_total::{t}"] = int(sum(n for (tt, r), n in rej.items() if tt == t))
R["rej_total::stg_activity"] = R["R60_activity_dup_merged"]
R["rej_total::stg_location"] = 0

# ------------------------------------------------------------------ scope
fin = act[act.rn == 1][["activity_id", "id_norm"]].copy()
title_by_id = act[act.rn == 1].set_index("activity_id").title
pk_country = set(attach(rc.copy()).query("cc == 'PK'").activity_id.dropna().astype(int))
pk_tx = set(tx[tx.cty == "PK"].activity_id.dropna().astype(int))
pk_loc = set(loc[loc.in_bbox].activity_id.dropna().astype(int))
basis = {}
for a in fin.activity_id.astype(int):
    t = title_by_id.get(a, "") or ""
    basis[a] = ("country" if a in pk_country else "tx_country" if a in pk_tx else "location" if a in pk_loc
                else "title" if "pakistan" in t.lower() else "none")
bc = pd.Series(basis).value_counts()
for b in ["country", "tx_country", "location", "title", "none"]:
    R[f"scope::{b}"] = int(bc.get(b, 0))

# ------------------------------------------------------------------ stg-level counts used by the log
a0 = pd.read_csv(os.path.join(CSV, "raw_activity.csv"), dtype=str, keep_default_na=False)
t0 = pd.read_csv(os.path.join(CSV, "raw_transaction.csv"), dtype=str, keep_default_na=False)
R["R01_cdata"] = int(sec.sector_name.str.contains(r"\+!\[cdata\[", regex=True).sum())
pat = r" ?comma(?!nd|s\b)"
R["R02_comma_cells"] = int(sum(df[c].str.contains(pat, regex=True).sum() for df, c in [
    (a0, "title"), (a0, "description_first"), (po, "org_name"), (t0, "provider_name"), (t0, "receiver_name"),
    (t0, "tx_description"), (sec, "sector_name"), (rr, "region_name")]))
R["R03_masked"] = int(po.org_name.str.strip().str.fullmatch(r"\*+").sum() + t0.receiver_name.str.strip().str.fullmatch(r"\*+").sum())
R["R04_title_ws"] = int((a0.title != a0.title.str.strip()).sum())
R["R05_blank_title"] = int((a0.title.str.strip() == "").sum())
R["R06_mojibake"] = int(a0.title.str.contains("\ufffd").sum() + t0.receiver_name.str.contains("\ufffd").sum() + t0.tx_description.str.contains("\ufffd").sum())
R["R10_tx_legacy_type"] = int((~t0.tx_type_code.str.fullmatch(r"[0-9]+")).sum())
R["R11_date_type_words"] = int((~adt.date_type.str.fullmatch(r"[0-9]+")).sum())
R["R12_role_words"] = int((~po.org_role.str.fullmatch(r"[0-9]+")).sum())
R["R13_hierarchy_leading0"] = int(a0.hierarchy.isin(["01", "02"]).sum())
R["R14_hierarchy_zero"] = int((a0.hierarchy == "0").sum())
R["R15_bool_words"] = int(a0.humanitarian.isin(["true", "false"]).sum() + t0.humanitarian.isin(["true", "false"]).sum())
dc = a0.default_currency.str.strip()
R["R16_default_cur_spelling"] = int(((dc != dc.str.upper()) | (dc == "USS")).sum())
R["R17_tied_invalid_act"] = int((~a0.default_tied_status_code.str.strip().isin(["", "3", "4", "5"])).sum())
R["R18_signif_invalid"] = int((~pm.significance.str.strip().isin(["", "0", "1", "2"])).sum())
R["R19_scope0"] = int((a0.activity_scope_code.str.strip() == "0").sum())
R["R21_vocab_default"] = int((nz(sec.vocabulary).isna()).sum() + (nz(rr.vocabulary).isna()).sum() + (nz(pm.vocabulary).isna()).sum())
R["R34_pct_out_of_range"] = int(sum(((num(df.percentage) < 0) | (num(df.percentage) > 100)).sum() for df in (sec, rr, rc)))
R["R43_lu_variants"] = int((a0.last_updated_datetime.str.strip().str.len() > 19).sum())
R["R44_lu_blank"] = int((a0.last_updated_datetime.str.strip() == "").sum())
R["R22_missing_code_rejected"] = R.get("rej::stg_sector::missing code", 0) + R.get("rej::stg_recipient_region::missing code", 0) + R.get("rej::stg_policy_marker::missing code", 0)
R["R23_country_invalid_rejected"] = R.get("rej::stg_recipient_country::invalid code", 0)
R["R24_org_identity_rejected"] = R.get("rej::stg_participating_org::no organisation identity", 0)

json.dump(R, open(os.path.join(OUT, "expected_counts.json"), "w"), indent=1, sort_keys=True)
for k_, v_ in sorted(R.items()):
    print(f"{k_:45s} {v_}")
