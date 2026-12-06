#!/usr/bin/env python3
"""
perf_capture.py -- Task 5 measurement runner (MySQL 8).  Reads perf_experiments.sql, executes every block in order and writes:
  perf_out/results.csv            one row per measured query
  perf_out/before_after_table.md  ready-to-paste table (the Task 5 deliverable)
  perf_out/plans/<id>.txt         EXPLAIN ANALYZE tree text      perf_out/plans/<id>.json   EXPLAIN FORMAT=JSON (cost, partitions)
  perf_out/build_costs.md         build time and size after every index/table build
For each measured query: EXPLAIN FORMAT=JSON (plan cost) -> EXPLAIN ANALYZE (actual plan) -> 1 warm-up -> N timed runs
(median wall time) -> rows examined (performance_schema.events_statements_history).
Usage:
  pip install mysql-connector-python
  python perf_capture.py --user root --database iati_pk                 (asks for the password)
  python perf_capture.py --user root --only P1,P3                       (P0 and Z always run)
Run on an otherwise idle machine; the whole file takes roughly 10-40 minutes depending on your PC.
"""
import argparse, csv, getpass, json, os, re, statistics, sys, time
import mysql.connector

MARK = re.compile(r'^--\s*@@\s*(EXP|DDLX|DDL|SQL)\s+([^|]*?)\s*(?:\|\s*(.*))?$')
HIST = ("SELECT ROWS_EXAMINED, ROWS_SENT, CREATED_TMP_DISK_TABLES, NO_INDEX_USED "
        "FROM performance_schema.events_statements_history "
        "WHERE THREAD_ID = (SELECT THREAD_ID FROM performance_schema.threads WHERE PROCESSLIST_ID = CONNECTION_ID()) "
        "ORDER BY EVENT_ID DESC LIMIT 1")


def parse(path):
    blocks, cur = [], None
    for line in open(path, encoding="utf-8"):
        m = MARK.match(line.strip())
        if m:
            if cur:
                blocks.append(cur)
            cur = {"kind": m.group(1), "label": m.group(2).strip(), "desc": (m.group(3) or "").strip(), "lines": []}
        elif cur is not None and not line.strip().startswith("--"):
            cur["lines"].append(line)
    if cur:
        blocks.append(cur)
    for b in blocks:
        b["stmts"] = [s.strip() for s in "".join(b.pop("lines")).split(";") if s.strip()]
    return blocks


def txt(x):
    return x.decode("utf-8") if isinstance(x, (bytes, bytearray)) else str(x)


def run_stmts(cur, stmts):
    for s in stmts:
        cur.execute(s)
        if cur.with_rows:
            cur.fetchall()


def table_sizes(cur, stmt):
    m = re.search(r"(?:\bON|\bTABLE(?:\s+IF\s+NOT\s+EXISTS)?)\s+`?(\w+)`?", stmt, re.I)
    if not m:
        return None
    cur.execute("SELECT ROUND(DATA_LENGTH/1048576,1), ROUND(INDEX_LENGTH/1048576,1) FROM information_schema.TABLES "
                "WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = %s", (m.group(1),))
    r = cur.fetchone()
    return (m.group(1), r[0], r[1]) if r else None


def measure(cur, label, q, runs, outdir):
    res = {"id": label}
    cur.execute("EXPLAIN FORMAT=JSON " + q)
    js = txt(cur.fetchall()[0][0])
    open(os.path.join(outdir, "plans", label + ".json"), "w", encoding="utf-8").write(js)
    m = re.search(r'"query_cost":\s*"([\d.]+)"', js)
    res["plan_cost"] = float(m.group(1)) if m else None
    parts = sorted(set(re.findall(r'"partitions":\s*\[([^\]]*)\]', js, re.S)))
    res["partitions"] = " | ".join(re.sub(r'[\s"]+', "", p) for p in parts) if parts else ""
    cur.execute("EXPLAIN ANALYZE " + q)
    ea = "\n".join(txt(r[0]) for r in cur.fetchall())
    open(os.path.join(outdir, "plans", label + ".txt"), "w", encoding="utf-8").write(ea)
    m = re.search(r"actual time=[\d.]+\.\.([\d.]+)", ea)
    res["explain_analyze_ms"] = float(m.group(1)) if m else None
    cur.execute(q)
    cur.fetchall()                                   # warm-up (buffer pool)
    times = []
    for _ in range(runs):
        t0 = time.perf_counter()
        cur.execute(q)
        cur.fetchall()
        times.append(time.perf_counter() - t0)
    try:
        cur.execute(HIST)
        h = cur.fetchone()
        res["rows_examined"], res["tmp_disk_tables"] = (int(h[0]), int(h[2])) if h else (None, None)
    except mysql.connector.Error:
        res["rows_examined"], res["tmp_disk_tables"] = None, None
    res["median_s"], res["min_s"], res["max_s"] = statistics.median(times), min(times), max(times)
    return res


def verdict(delta):
    if delta is None:
        return "baseline"
    if delta <= -30:
        return "HELPED (>=30% faster)"
    if delta <= -10:
        return "marginal (10-30% faster)"
    if delta < 10:
        return "NO EFFECT (<10%)"
    return "WORSE (>10% slower)"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=3306)
    ap.add_argument("--user", default="root")
    ap.add_argument("--password")
    ap.add_argument("--database", default="iati_pk")
    ap.add_argument("--file", default="perf_experiments.sql")
    ap.add_argument("--out", default="perf_out")
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--only", help="comma list of experiment ids, e.g. P1,P3 (P0 and Z always run)")
    a = ap.parse_args()
    pw = a.password if a.password is not None else getpass.getpass("MySQL password: ")
    os.makedirs(os.path.join(a.out, "plans"), exist_ok=True)
    cn = mysql.connector.connect(host=a.host, port=a.port, user=a.user, password=pw, database=a.database, autocommit=True)
    cur = cn.cursor()
    cur.execute("SET SESSION information_schema_stats_expiry = 0")
    cur.execute("SELECT VERSION(), @@innodb_buffer_pool_size/1048576")
    ver, bp = cur.fetchone()
    print(f"MySQL {ver}   innodb_buffer_pool_size = {float(bp):.0f} MB")
    only = {x.strip().upper() for x in a.only.split(",")} if a.only else None
    results, builds, active, group_title = [], [], True, {}
    for b in parse(a.file):
        k, lab = b["kind"], b["label"]
        if k == "EXP":
            gid = lab.split()[0].upper()
            active = only is None or gid in only or gid in ("P0", "Z")
            group_title[gid] = b["desc"]
            print(f"\n=== {gid} {b['desc']} {'(skipped)' if not active else ''}")
            continue
        if not active:
            continue
        if k == "DDLX":
            for s in b["stmts"]:
                try:
                    cur.execute(s)
                    if cur.with_rows:
                        cur.fetchall()
                except mysql.connector.Error:
                    pass
        elif k == "DDL":
            t0 = time.perf_counter()
            try:
                run_stmts(cur, b["stmts"])
            except mysql.connector.Error as err:
                print(f"  DDL {lab} failed: {err} (skipping...)")
            dt = time.perf_counter() - t0
            sz = table_sizes(cur, b["stmts"][0] if b["stmts"] else "")
            builds.append({"step": lab, "seconds": dt, "table": sz[0] if sz else "", "data_mb": sz[1] if sz else "", "index_mb": sz[2] if sz else ""})
            print(f"  DDL {lab}: {dt:.1f}s" + (f"  [{sz[0]} data {sz[1]} MB, index {sz[2]} MB]" if sz else ""))
        elif k == "SQL":
            print(f"  measuring {lab} ...", flush=True)
            r = measure(cur, lab, b["stmts"][0], a.runs, a.out)
            r["description"] = b["desc"]
            r["exp"] = lab.split(".")[0]
            results.append(r)
            print(f"    median {r['median_s']:.2f}s  rows_examined={r['rows_examined']}  cost={r['plan_cost']}")
    base = {}
    for r in results:
        base.setdefault(r["exp"], r)
        b0 = base[r["exp"]]
        r["delta_pct"] = None if b0 is r else round(100 * (r["median_s"] - b0["median_s"]) / b0["median_s"], 1)
        r["verdict"] = verdict(r["delta_pct"])
    keys = ["exp", "id", "description", "median_s", "min_s", "max_s", "rows_examined", "plan_cost", "explain_analyze_ms",
            "tmp_disk_tables", "partitions", "delta_pct", "verdict"]
    with open(os.path.join(a.out, "results.csv"), "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=keys, extrasaction="ignore")
        w.writeheader()
        w.writerows(results)
    with open(os.path.join(a.out, "build_costs.md"), "w", encoding="utf-8") as f:
        f.write("| Step | Build seconds | Table | Data MB | Index MB |\n|---|---:|---|---:|---:|\n")
        for x in builds:
            f.write(f"| {x['step']} | {x['seconds']:.1f} | {x['table']} | {x['data_mb']} | {x['index_mb']} |\n")
    with open(os.path.join(a.out, "before_after_table.md"), "w", encoding="utf-8") as f:
        f.write(f"# before_after_table.md (auto-generated by perf_capture.py)\n\nMySQL {ver} | innodb_buffer_pool_size {float(bp):.0f} MB | "
                f"wall time = median of {a.runs} warm runs | rows examined from performance_schema | plan cost from EXPLAIN FORMAT=JSON\n\n")
        cur_exp = None
        for r in results:
            if r["exp"] != cur_exp:
                cur_exp = r["exp"]
                f.write(f"\n## {cur_exp} - {group_title.get(cur_exp, '')}\n\n| ID | Variant | Wall s (median) | min-max s | Rows examined | Plan cost | EXPLAIN ANALYZE ms | Change vs A | Verdict |\n|---|---|---:|---|---:|---:|---:|---:|---|\n")
            d = "" if r["delta_pct"] is None else f"{r['delta_pct']:+.1f}%"
            f.write(f"| {r['id']} | {r['description']} | {r['median_s']:.2f} | {r['min_s']:.2f}-{r['max_s']:.2f} | "
                    f"{r['rows_examined'] if r['rows_examined'] is not None else 'n/a'} | {r['plan_cost'] if r['plan_cost'] is not None else 'n/a'} | "
                    f"{r['explain_analyze_ms'] if r['explain_analyze_ms'] is not None else 'n/a'} | {d} | {r['verdict']} |\n")
        f.write("\n## Build cost and size of every index / table\n\n")
        f.write(open(os.path.join(a.out, "build_costs.md"), encoding="utf-8").read())
    print(f"\nDone. See {a.out}/before_after_table.md")
    cn.close()


if __name__ == "__main__":
    main()