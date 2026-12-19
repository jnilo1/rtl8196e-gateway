#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-only
"""Weekly kernel watch: how far the pinned kernel is behind, and which CVEs that matters for.

    kernel_watch.py --vulns <vulns.git checkout> [--line 6.18] [--previous <issue body>]
                    --out-md <report.md> --out-json <state.json>

Reads, without building anything:

  - platform.pin, then kernel/lines.tsv of rtl8196e-linux at that commit: the
    point release this firmware ships (--pinned-version overrides it, for tests);
  - the latest rtl8196e-linux tag and its lines.tsv: what a bump would take;
  - kernel.org releases.json and the tarball index: the latest point release of
    the line, whether the line is end of life, and when each release came out;
  - the kernel CNA records (vulns.git, cve/published/*/*.json): each CVE whose
    fix entered the line after the pinned release, crossed with the files the
    production build compiles (deps/<pinned version>.txt, from kernel_deps.py).

The report is the body of a single GitHub issue; the JSON says whether to
raise the alarm. It informs only: the bump stays a decision of the maintainer.

Alert when any of: the pin is ALERT_VERSIONS point releases behind or the first
missing release is older than ALERT_DAYS days; a CVE fixed since the pin touches
a compiled file of the network stack; the line is end of life; the compiled
file list of the pinned release is missing. "notify" is set only when the
alert switches on (off in the previous report, on in this one): that is the
one event that mails the maintainer. While it stays on, new CVEs only update
the report ("new_network" lists the network ones the previous report lacked).
"""
import argparse
import datetime as dt
import json
import os
import re
import sys
import urllib.request
from pathlib import Path

ALERT_VERSIONS = 4
ALERT_DAYS = 42
NETWORK = ("net/", "drivers/net/", "include/net/", "include/linux/netdevice.h",
           "include/linux/skbuff.h", "include/uapi/linux/if_")
STATE_MARK = "kernel-watch-state"
HERE = Path(__file__).resolve().parent
KERNEL_DIR = HERE.parents[1]          # 32-Kernel/
PROJECT = KERNEL_DIR.parents[1]       # repository root


def fetch(url, token=None):
    req = urllib.request.Request(url, headers={"User-Agent": "kernel-watch"})
    if token and url.startswith("https://api.github.com/"):
        req.add_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read().decode()


def read_pin(path):
    pin = {}
    for line in Path(path).read_text().splitlines():
        if "=" in line and not line.startswith("#"):
            k, v = line.split("=", 1)
            pin[k.strip()] = v.strip()
    m = re.match(r"https://github\.com/([^/]+)/([^/.]+)", pin.get("url", ""))
    if not m or not pin.get("commit"):
        sys.exit(f"kernel_watch.py: {path} needs a GitHub url= and a commit=")
    return pin, m.group(1), m.group(2)


def line_version(lines_tsv, line):
    for row in lines_tsv.splitlines():
        cols = row.split("\t")
        if len(cols) >= 2 and cols[0] == line:
            return cols[1]
    return None


def point(version):
    return int(version.rsplit(".", 1)[1])


def latest_tag(owner, repo, token):
    tags = json.loads(fetch(f"https://api.github.com/repos/{owner}/{repo}/tags?per_page=100", token))
    semver = [t["name"] for t in tags if re.fullmatch(r"v\d+\.\d+\.\d+", t["name"])]
    return max(semver, key=lambda t: tuple(int(x) for x in t[1:].split("."))) if semver else None


def release_dates(line):
    major = line.split(".")[0]
    index = fetch(f"https://cdn.kernel.org/pub/linux/kernel/v{major}.x/")
    dates = {}
    for v, d in re.findall(r"linux-(" + re.escape(line) + r"\.\d+)\.tar\.xz</a>\s+(\d{2}-\w{3}-\d{4})", index):
        dates[v] = dt.datetime.strptime(d, "%d-%b-%Y").date()
    return dates


def cves_fixed_between(vulns, line, low, high):
    """CVE records whose fix entered <line> in a release in (low, high]."""
    found = []
    for path in sorted(Path(vulns, "cve/published").glob("*/*.json")):
        try:
            cna = json.loads(path.read_text())["containers"]["cna"]
        except (ValueError, KeyError):
            continue
        fixed, files = None, set()
        for aff in cna.get("affected", []):
            files.update(aff.get("programFiles", []))
            for v in aff.get("versions", []):
                if (v.get("versionType") == "semver" and v.get("status") == "unaffected"
                        and v.get("lessThanOrEqual") == f"{line}.*"
                        and re.fullmatch(re.escape(line) + r"\.\d+", v.get("version", ""))):
                    fixed = v["version"]
        if fixed and low < point(fixed) <= high:
            found.append({"id": path.stem, "fixed": fixed, "files": sorted(files),
                          "title": cna.get("title", "")})
    return found


def shown(path):
    """A path as the report shows it: relative to the repository when inside it."""
    try:
        return str(path.resolve().relative_to(PROJECT))
    except ValueError:
        return str(path)


def previous_state(path):
    if not path or not Path(path).is_file():
        return {}
    m = re.search(r"<!-- " + STATE_MARK + r" (\{.*?\}) -->", Path(path).read_text(), re.S)
    return json.loads(m.group(1)) if m else {}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--line", default="6.18")
    ap.add_argument("--pin", default=PROJECT / "platform.pin", type=Path)
    ap.add_argument("--deps-dir", default=KERNEL_DIR / "deps", type=Path)
    ap.add_argument("--vulns", required=True, type=Path, help="checkout of vulns.git (cve/published)")
    ap.add_argument("--pinned-version", help="override the pinned point release (tests)")
    ap.add_argument("--previous", help="previous issue body, to tell what is new")
    ap.add_argument("--out-md", required=True, type=Path)
    ap.add_argument("--out-json", required=True, type=Path)
    args = ap.parse_args()
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    today = dt.datetime.now(dt.timezone.utc).date()
    line = args.line

    pin, owner, repo = read_pin(args.pin)
    raw = f"https://raw.githubusercontent.com/{owner}/{repo}"
    pinned = args.pinned_version or line_version(fetch(f"{raw}/{pin['commit']}/kernel/lines.tsv"), line)
    if not pinned:
        sys.exit(f"kernel_watch.py: line {line} is not in lines.tsv at {pin['commit']}")
    tag = latest_tag(owner, repo, token)
    platform = line_version(fetch(f"{raw}/{tag}/kernel/lines.tsv"), line) if tag else None

    releases = json.loads(fetch("https://www.kernel.org/releases.json"))["releases"]
    rel = next((r for r in releases if r["version"].startswith(line + ".")), None)
    latest = rel["version"] if rel else pinned
    eol = bool(rel and rel.get("iseol")) or rel is None
    dates = release_dates(line)
    behind = max(point(latest) - point(pinned), 0)
    first_missing = f"{line}.{point(pinned) + 1}" if behind else None
    lag_days = (today - dates[first_missing]).days if first_missing in dates else 0

    deps_file = args.deps_dir / f"{pinned}.txt"
    deps = None
    if deps_file.is_file():
        deps = {l for l in deps_file.read_text().splitlines() if l and not l.startswith("#")}
    cves = cves_fixed_between(args.vulns, line, point(pinned), point(latest)) if behind else []
    ours, unknown = [], 0
    for c in cves:
        if not c["files"]:
            unknown += 1
            continue
        hit = sorted(set(c["files"]) & deps) if deps is not None else []
        if hit:
            c["hit"] = hit
            c["network"] = any(f.startswith(NETWORK) for f in hit)
            ours.append(c)
    network = [c["id"] for c in ours if c["network"]]

    reasons = []
    if behind >= ALERT_VERSIONS:
        reasons.append(f"{behind} point releases behind (threshold {ALERT_VERSIONS})")
    if lag_days > ALERT_DAYS:
        reasons.append(f"{first_missing} has been out for {lag_days} days (threshold {ALERT_DAYS})")
    if network:
        reasons.append(f"{len(network)} CVE(s) fixed since {pinned} touch the compiled network stack")
    if eol:
        reasons.append(f"the {line} line is end of life or no longer listed by kernel.org")
    if deps is None:
        reasons.append(f"no compiled-file list {shown(deps_file)}: CVEs not crossed")
    prev = previous_state(args.previous)
    new_network = sorted(set(network) - set(prev.get("network", [])))
    alert = bool(reasons)
    notify = alert and not prev.get("alert")

    if not behind:
        status = "up to date"
    elif alert:
        status = "ALERT"
    else:
        status = f"{behind} behind"
    title = f"Kernel watch {line}: {pinned} pinned, {latest} available — {status}"
    state = {"line": line, "pinned": pinned, "latest": latest, "platform": platform, "tag": tag,
             "behind": behind, "lag_days": lag_days, "alert": alert, "notify": notify,
             "reasons": reasons, "network": network, "new_network": new_network,
             "cves": [c["id"] for c in ours], "title": title, "date": today.isoformat()}

    md = [f"Weekly kernel watch, {today.isoformat()}. It informs only: a bump is started by hand "
          "(kernel bump workflow or `/update-kernel`).", "",
          "| | |", "|---|---|",
          f"| Pinned (`platform.pin` {pin.get('tag') or pin['commit'][:12]}) | {pinned} |",
          f"| Latest rtl8196e-linux tag | {tag or '—'} ({platform or '—'}) |",
          f"| Latest on kernel.org | {latest}{' (end of life)' if eol else ''} |",
          f"| Behind | {behind} point release(s)"
          + (f", {first_missing} out since {dates.get(first_missing)} ({lag_days} days)" if behind else "") + " |",
          f"| CVEs fixed since the pin | {len(cves)}, of which {len(ours)} touch compiled files"
          + (f" ({unknown} name no file)" if unknown else "") + " |", ""]
    if reasons:
        md += ["**Alert:**", ""] + [f"- {r}" for r in reasons] + [""]
    if ours:
        md += ["| CVE | Fixed in | Compiled files touched | |", "|---|---|---|---|"]
        for c in sorted(ours, key=lambda c: (not c["network"], point(c["fixed"]), c["id"])):
            files = ", ".join(f"`{f}`" for f in c["hit"][:4]) + (" …" if len(c["hit"]) > 4 else "")
            md.append(f"| [{c['id']}](https://www.cve.org/CVERecord?id={c['id']}) | {c['fixed']} | "
                      f"{files} | {'network' if c['network'] else ''} |")
        md.append("")
    md += [f"Compiled files: `{shown(deps_file)}`"
           + ("" if deps is not None else " (missing)") + ". CVE records: kernel.org vulns.git.", "",
           f"<!-- {STATE_MARK} {json.dumps({'alert': alert, 'network': network})} -->", ""]
    args.out_md.write_text("\n".join(md))
    args.out_json.write_text(json.dumps(state, indent=2) + "\n")
    print(title)
    for r in reasons:
        print("  alert:", r)


if __name__ == "__main__":
    main()
