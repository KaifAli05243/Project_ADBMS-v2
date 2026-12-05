#!/usr/bin/env python3
"""
00_xml_to_csv.py  --  Structural shredder: IATI 2.03 nested XML -> flat raw CSV files.

WHY THIS EXISTS
  MySQL's LOAD XML only reads flat <row> XML, so the nested IATI file cannot be loaded
  directly. This script ONLY flattens structure. It performs NO cleaning:
    * values are written exactly as found (whitespace, 'comma' artefacts, bad dates kept)
    * missing attribute/element  -> empty string  (SQL later: NULLIF(TRIM(col),''))
    * for multi-valued narratives we keep the FIRST <narrative> only (documented rule S1)
    * for transaction child elements that can repeat (sector, recipient-country) we keep
      the FIRST occurrence (documented rule S2); counts are kept in n_* columns
  All cleaning / typing / de-duplication happens in SQL (03_transform.sql).

PRIVACY DECISION (rule S3)
  <contact-info> (person names, e-mails, phones) is NOT extracted. Data minimisation.

USAGE
  python 00_xml_to_csv.py  IATI_Dataset_-_Pakistan.xml  ./csv_out  [--limit N]
  --limit N  : stop after N activities (for quick tests / sample)

OUTPUT  (UTF-8, comma-separated, all fields double-quoted, header row, \n line ends)
  raw_activity.csv  raw_activity_date.csv  raw_participating_org.csv  raw_sector.csv
  raw_recipient_country.csv  raw_recipient_region.csv  raw_transaction.csv
  raw_budget.csv  raw_location.csv  raw_related_activity.csv  raw_policy_marker.csv
  shred_manifest.csv   (rows written per file -> used in row-count reconciliation)
"""
import csv
import os
import sys
import hashlib
import xml.etree.ElementTree as ET

XML_LANG = "{http://www.w3.org/XML/1998/namespace}lang"

SCHEMAS = {
    "raw_activity": [
        "activity_seq", "iati_identifier", "last_updated_datetime", "xml_lang",
        "default_currency", "hierarchy", "humanitarian", "linked_data_uri",
        "budget_not_provided", "reporting_org_ref", "reporting_org_type",
        "reporting_org_secondary", "reporting_org_name", "title", "description_first",
        "activity_status_code", "activity_scope_code", "collaboration_type_code",
        "default_flow_type_code", "default_finance_type_code", "default_aid_type_code",
        "default_tied_status_code", "capital_spend_pct",
        "n_transactions", "n_title_narratives"],
    "raw_activity_date": ["activity_seq", "date_type", "iso_date"],
    "raw_participating_org": ["activity_seq", "org_ref", "org_type", "org_role",
                              "org_name", "activity_id", "crs_channel_code"],
    "raw_sector": ["activity_seq", "sector_code", "vocabulary", "percentage", "sector_name"],
    "raw_recipient_country": ["activity_seq", "country_code", "percentage"],
    "raw_recipient_region": ["activity_seq", "region_code", "vocabulary", "percentage", "region_name"],
    "raw_transaction": [
        "activity_seq", "tx_ref", "humanitarian", "tx_type_code", "tx_date", "value_amount",
        "value_currency", "value_date", "provider_ref", "provider_type",
        "provider_activity_id", "provider_name", "receiver_ref", "receiver_type",
        "receiver_activity_id", "receiver_name", "tx_description", "aid_type_code",
        "finance_type_code", "flow_type_code", "tied_status_code",
        "disbursement_channel_code", "sector_code", "recipient_country_code",
        "n_sectors", "n_recipient_countries"],
    "raw_budget": ["activity_seq", "budget_type", "budget_status", "period_start",
                   "period_end", "value_amount", "value_currency", "value_date"],
    "raw_location": ["activity_seq", "location_ref", "location_name", "location_description",
                     "location_reach_code", "location_id_vocab", "location_id_code",
                     "admin_vocab", "admin_level", "admin_code", "exactness_code",
                     "location_class_code", "feature_designation_code", "point_srs", "point_pos"],
    "raw_related_activity": ["activity_seq", "related_ref", "related_type"],
    "raw_policy_marker": ["activity_seq", "marker_code", "vocabulary", "significance", "marker_name"],
}


def a(el, name):
    """attribute or ''"""
    return el.get(name, "") if el is not None else ""


def t(el):
    """raw text (NOT stripped) or ''"""
    return (el.text or "") if el is not None else ""


def first_narr(el):
    if el is None:
        return ""
    n = el.find("narrative")
    return t(n)


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(1)
    src, out = sys.argv[1], sys.argv[2]
    limit = None
    if "--limit" in sys.argv:
        limit = int(sys.argv[sys.argv.index("--limit") + 1])
    os.makedirs(out, exist_ok=True)

    files, writers, counts = {}, {}, {}
    for name, cols in SCHEMAS.items():
        f = open(os.path.join(out, name + ".csv"), "w", newline="", encoding="utf-8")
        w = csv.writer(f, quoting=csv.QUOTE_ALL, lineterminator="\n")
        w.writerow(cols)
        files[name], writers[name], counts[name] = f, w, 0

    def emit(name, row):
        writers[name].writerow(row)
        counts[name] += 1

    seq = 0
    for ev, act in ET.iterparse(src, events=("end",)):
        if act.tag != "iati-activity":
            continue
        seq += 1
        rep = act.find("reporting-org")
        title = act.find("title")
        desc = act.find("description")
        txs = act.findall("transaction")
        emit("raw_activity", [
            seq, t(act.find("iati-identifier")), a(act, "last-updated-datetime"),
            a(act, XML_LANG), a(act, "default-currency"), a(act, "hierarchy"),
            a(act, "humanitarian"), a(act, "linked-data-uri"), a(act, "budget-not-provided"),
            a(rep, "ref"), a(rep, "type"), a(rep, "secondary-reporter"), first_narr(rep),
            first_narr(title), first_narr(desc),
            a(act.find("activity-status"), "code"), a(act.find("activity-scope"), "code"),
            a(act.find("collaboration-type"), "code"),
            a(act.find("default-flow-type"), "code"), a(act.find("default-finance-type"), "code"),
            a(act.find("default-aid-type"), "code"), a(act.find("default-tied-status"), "code"),
            a(act.find("capital-spend"), "percentage"),
            len(txs), len(title.findall("narrative")) if title is not None else 0])

        for d in act.findall("activity-date"):
            emit("raw_activity_date", [seq, a(d, "type"), a(d, "iso-date")])
        for p in act.findall("participating-org"):
            emit("raw_participating_org", [seq, a(p, "ref"), a(p, "type"), a(p, "role"),
                                           first_narr(p), a(p, "activity-id"),
                                           a(p, "crs-channel-code")])
        for s in act.findall("sector"):
            emit("raw_sector", [seq, a(s, "code"), a(s, "vocabulary"), a(s, "percentage"),
                                first_narr(s)])
        for c in act.findall("recipient-country"):
            emit("raw_recipient_country", [seq, a(c, "code"), a(c, "percentage")])
        for r in act.findall("recipient-region"):
            emit("raw_recipient_region", [seq, a(r, "code"), a(r, "vocabulary"),
                                          a(r, "percentage"), first_narr(r)])
        for b in act.findall("budget"):
            v = b.find("value")
            emit("raw_budget", [seq, a(b, "type"), a(b, "status"),
                                a(b.find("period-start"), "iso-date"),
                                a(b.find("period-end"), "iso-date"),
                                t(v), a(v, "currency"), a(v, "value-date")])
        for l in act.findall("location"):
            lid, adm, pt = l.find("location-id"), l.find("administrative"), l.find("point")
            emit("raw_location", [
                seq, a(l, "ref"), first_narr(l.find("name")), first_narr(l.find("description")),
                a(l.find("location-reach"), "code"), a(lid, "vocabulary"), a(lid, "code"),
                a(adm, "vocabulary"), a(adm, "level"), a(adm, "code"),
                a(l.find("exactness"), "code"), a(l.find("location-class"), "code"),
                a(l.find("feature-designation"), "code"), a(pt, "srsName"),
                t(pt.find("pos")) if pt is not None else ""])
        for r in act.findall("related-activity"):
            emit("raw_related_activity", [seq, a(r, "ref"), a(r, "type")])
        for m in act.findall("policy-marker"):
            emit("raw_policy_marker", [seq, a(m, "code"), a(m, "vocabulary"),
                                       a(m, "significance"), first_narr(m)])

        for x in txs:
            v, pv, rc = x.find("value"), x.find("provider-org"), x.find("receiver-org")
            secs, ctys = x.findall("sector"), x.findall("recipient-country")
            emit("raw_transaction", [
                seq, a(x, "ref"), a(x, "humanitarian"), a(x.find("transaction-type"), "code"),
                a(x.find("transaction-date"), "iso-date"), t(v), a(v, "currency"),
                a(v, "value-date"),
                a(pv, "ref"), a(pv, "type"), a(pv, "provider-activity-id"), first_narr(pv),
                a(rc, "ref"), a(rc, "type"), a(rc, "receiver-activity-id"), first_narr(rc),
                first_narr(x.find("description")), a(x.find("aid-type"), "code"),
                a(x.find("finance-type"), "code"), a(x.find("flow-type"), "code"),
                a(x.find("tied-status"), "code"), a(x.find("disbursement-channel"), "code"),
                a(secs[0], "code") if secs else "", a(ctys[0], "code") if ctys else "",
                len(secs), len(ctys)])

        act.clear()
        if limit and seq >= limit:
            break

    for f in files.values():
        f.close()

    with open(os.path.join(out, "shred_manifest.csv"), "w", newline="", encoding="utf-8") as mf:
        w = csv.writer(mf, lineterminator="\n")
        w.writerow(["file", "data_rows_written", "sha256"])
        for name in SCHEMAS:
            p = os.path.join(out, name + ".csv")
            h = hashlib.sha256(open(p, "rb").read()).hexdigest()
            w.writerow([name + ".csv", counts[name], h])
            print(f"{name:26s} {counts[name]:>10,d} rows")
    print("activities shredded:", seq)


if __name__ == "__main__":
    main()
