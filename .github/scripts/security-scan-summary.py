#!/usr/bin/env python3
"""Summarize the reports security-scan.sh wrote into summary.md and summary.json.

Counts findings by severity per scanner and lists the worst few of each. It never
prints matched source text: gitleaks findings show rule, file and commit only, and
Semgrep and Trivy findings show rule, file and line.

Usage: security-scan-summary.py OUT_DIR
"""
import json
import os
import re
import sys
from collections import Counter
from pathlib import Path

SEVERITIES = ["critical", "high", "medium", "low", "unrated"]
RANK = {s: i for i, s in enumerate(SEVERITIES)}
TOP = 10

out = Path(sys.argv[1])


def load(name):
    p = out / name
    if not p.exists() or p.stat().st_size == 0:
        return None
    with p.open() as f:
        return json.load(f)


def norm(sev):
    s = (sev or "").strip().lower()
    return {"error": "high", "moderate": "medium", "warning": "medium", "info": "low",
            "negligible": "low", "unknown": "unrated", "": "unrated"}.get(s, s if s in RANK else "unrated")


def cvss_bucket(score):
    try:
        v = float(score)
    except (TypeError, ValueError):
        return None
    return "critical" if v >= 9 else "high" if v >= 7 else "medium" if v >= 4 else "low" if v > 0 else None


def vkey(v):
    return [int(x) for x in re.findall(r"\d+", str(v))[:4]]


def cell(text, limit=90):
    t = str(text).replace("|", "\\|").replace("\n", " ").replace("`", "'")
    return t if len(t) <= limit else t[: limit - 1] + "…"


def gitleaks():
    rows = []
    for f in load("gitleaks.json") or []:
        rows.append({"severity": "unrated", "id": f.get("RuleID"), "where": f"{f.get('File')}:{f.get('StartLine')}",
                     "extra": f"commit {str(f.get('Commit'))[:9]} ({str(f.get('Date'))[:10]})"})
    return rows, "Rule", "File:line", "Commit"


def osv():
    rows, seen = [], set()
    for res in (load("osv-scanner.json") or {}).get("results") or []:
        for pkg in res.get("packages") or []:
            p = pkg.get("package", {})
            vulns = {v["id"]: v for v in pkg.get("vulnerabilities") or []}
            for g in pkg.get("groups") or []:
                ids = g.get("ids") or []
                key = (p.get("name"), p.get("version"), tuple(sorted(ids)))
                if key in seen:
                    continue
                seen.add(key)
                sev = cvss_bucket(g.get("max_severity"))
                fixed = set()
                for vid in ids:
                    v = vulns.get(vid, {})
                    sev = sev or norm((v.get("database_specific") or {}).get("severity"))
                    for a in v.get("affected") or []:
                        if (a.get("package") or {}).get("name") == p.get("name"):
                            for r in a.get("ranges") or []:
                                fixed.update(e["fixed"] for e in r.get("events", []) if "fixed" in e)
                alias = next((x for x in (g.get("aliases") or ids) if x.startswith("CVE-")), ids[0] if ids else "?")
                # The lowest fix above the installed version; advisories list one
                # fix per affected range, most of them for other release lines.
                newer = sorted((f for f in fixed if vkey(f) > vkey(p.get("version", ""))), key=vkey)
                rows.append({"severity": sev or "unrated", "id": f"{alias}",
                             "where": f"{p.get('ecosystem')}/{p.get('name')} {p.get('version')}",
                             "extra": f"fixed in {newer[0]}" if newer else "no fix listed",
                             "fixable": bool(newer)})
    return rows, "Advisory", "Package", "Fix"


def semgrep():
    data = load("semgrep.json") or {}
    rows = []
    for r in data.get("results") or []:
        rows.append({"severity": norm((r.get("extra") or {}).get("severity")),
                     "id": r.get("check_id", "").split(".")[-1],
                     "where": f"{r.get('path')}:{(r.get('start') or {}).get('line')}",
                     "extra": ((r.get("extra") or {}).get("metadata") or {}).get("confidence", "") or ""})
    notes = Counter((e.get("type")[0] if isinstance(e.get("type"), list) else e.get("type")) for e in data.get("errors") or [])
    return rows, "Rule", "File:line", "Confidence", notes


def trivy(name):
    rows, seen, misconf = [], set(), {}
    for res in (load(name) or {}).get("Results") or []:
        target = res.get("Target")
        for m in res.get("Misconfigurations") or []:
            if m.get("Status") == "PASS":
                continue
            # One row per check and location: a for_each over N roles is one
            # finding with N instances, not N findings.
            line = (m.get("CauseMetadata") or {}).get("StartLine")
            key = (m.get("AVDID") or m.get("ID"), target, line)
            if key in misconf:
                misconf[key]["n"] += 1
                continue
            misconf[key] = {"severity": norm(m.get("Severity")), "id": key[0], "n": 1,
                            "where": f"{target}:{line}" if line else target, "title": m.get("Title", "")}
    for r in misconf.values():
        rows.append({**r, "where": r["where"] + (f" (×{r['n']})" if r["n"] > 1 else ""), "extra": r["title"]})
    for res in (load(name) or {}).get("Results") or []:
        for v in res.get("Vulnerabilities") or []:
            key = (v.get("PkgName"), v.get("InstalledVersion"), v.get("VulnerabilityID"))
            if key in seen:
                continue
            seen.add(key)
            fixes = [f.strip() for f in (v.get("FixedVersion") or "").split(",") if f.strip()]
            newer = sorted((f for f in fixes if vkey(f) > vkey(v.get("InstalledVersion", ""))), key=vkey)
            fix = newer[0] if newer else ", ".join(fixes)
            rows.append({"severity": norm(v.get("Severity")), "id": v.get("VulnerabilityID"),
                         "where": f"{v.get('PkgName')} {v.get('InstalledVersion')}",
                         "extra": f"fixed in {fix}" if fix else "no fix yet",
                         "fixable": bool(fix)})
    return rows


NUGET = re.compile(r"warning (NU190[1-4]): Package '([^']+)' (\S+) has a known (\w+) severity vulnerability, (\S+)")


def nuget():
    log = out / "nuget-restore.log"
    if not log.exists():
        return None
    rows, seen = [], set()
    for m in NUGET.finditer(log.read_text(errors="replace")):
        code, name, ver, sev, url = m.groups()
        if (name, ver, url) in seen:
            continue
        seen.add((name, ver, url))
        rows.append({"severity": norm(sev), "id": url.rstrip("].").split("/")[-1], "where": f"NuGet/{name} {ver}",
                     "extra": code})
    (out / "nuget-audit.json").write_text(json.dumps(rows, indent=1))
    return rows


SCANNERS = [
    # status file, label, what it checks
    ("gitleaks", "gitleaks", "secrets in git history"),
    ("osv-scanner", "osv-scanner", "known-vulnerable dependencies (lockfiles)"),
    ("nuget-audit", "NuGet audit", "known-vulnerable NuGet packages, transitive included"),
    ("trivy-fs", "Trivy fs", "known-vulnerable dependencies (manifests)"),
    ("semgrep", "Semgrep", "SAST"),
    ("trivy-config", "Trivy config", "Dockerfile / IaC misconfiguration"),
    ("trivy-image", "Trivy image", "vulnerable OS and language packages in the image"),
]


def collect(key):
    if key == "gitleaks":
        r, *heads = gitleaks()
        return r, heads, None
    if key == "osv-scanner":
        r, *heads = osv()
        return r, heads, None
    if key == "semgrep":
        r, a, b, c, notes = semgrep()
        return r, [a, b, c], notes
    if key == "nuget-audit":
        return nuget() or [], ["Advisory", "Package", "Code"], None
    name = {"trivy-config": "trivy-config.json", "trivy-fs": "trivy-fs.json", "trivy-image": "trivy-image.json"}[key]
    heads = ["Check", "File:line", "Title"] if key == "trivy-config" else ["Advisory", "Package", "Fix"]
    return trivy(name), heads, None


meta = load("meta.json") or {}
lines = ["## Security scan (report-only)", ""]
if meta:
    lines += [f"Mode **{meta.get('mode')}**"
              + (f" against `{str(meta.get('base'))[:9]}`" if meta.get("mode") == "diff" else "")
              + f" · commit `{str(meta.get('head'))[:9]}` · {meta.get('tools', '')}", ""]
lines += ["| Scanner | Checks | Run | Critical | High | Medium | Low | Unrated | Total | Fixable |",
          "|---|---|---|---:|---:|---:|---:|---:|---:|---:|"]
summary, details = {}, []
for key, label, what in SCANNERS:
    st = out / "status" / key
    if not st.exists():
        continue
    status = st.read_text().strip()
    rows, heads, notes = collect(key) if status != "error" else ([], [], None)
    c = Counter(r["severity"] for r in rows)
    fixable = sum(1 for r in rows if r.get("fixable"))
    has_fix = any("fixable" in r for r in rows) or key in ("osv-scanner", "trivy-fs", "trivy-image")
    summary[key] = {"status": status, "total": len(rows), **{s: c.get(s, 0) for s in SEVERITIES},
                    **({"fixable": fixable} if has_fix else {})}
    run = {"error": "⚠️ scanner failed", "empty": "no manifests found"}.get(status, "ok")
    lines.append(f"| {label} | {what} | {run} | " + " | ".join(str(c.get(s, 0)) for s in SEVERITIES)
                 + f" | **{len(rows)}** | {fixable if has_fix else '–'} |")
    if notes:
        summary[key]["scan_errors"] = dict(notes)
    if rows:
        # Worst first; within a severity, the ones with a fix available first,
        # since those are what someone can act on today.
        rows.sort(key=lambda r: (RANK[r["severity"]], not r.get("fixable", False), r["id"] or ""))
        details += ["", f"<details><summary><b>{label}</b>: {len(rows)} finding(s), worst {min(TOP, len(rows))} shown</summary>", "",
                    f"| Severity | {heads[0]} | {heads[1]} | {heads[2]} |", "|---|---|---|---|"]
        details += [f"| {r['severity']} | {cell(r['id'])} | {cell(r['where'])} | {cell(r['extra'], 70)} |" for r in rows[:TOP]]
        if key == "gitleaks":
            details += ["", "Values are redacted. A rule hit is a candidate, not a confirmed secret."]
        details += ["", "</details>"]
    if notes:
        details += ["", f"{label} could not fully analyze some files: "
                    + ", ".join(f"{n} {k}" for k, n in notes.most_common()) + ". Those files are partly unscanned."]

lines += details
lines += ["", "Severity: CVSS or the advisory's own rating for dependencies; the rule's rating for Semgrep "
          "(ERROR → high, WARNING → medium, INFO → low) and Trivy. gitleaks has no severity. "
          "Full JSON reports are in this run's `security-reports` artifact."]
md = "\n".join(lines) + "\n"
(out / "summary.md").write_text(md)
(out / "summary.json").write_text(json.dumps({"meta": meta, "scanners": summary}, indent=1))
if os.environ.get("GITHUB_STEP_SUMMARY"):
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
        f.write(md)
print(md)
