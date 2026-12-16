"""Check every package in pubspec.lock against the OSV database (osv.dev).

Exits 1 when any package has an advisory. Sends only package names and
versions. Used by .github/workflows/security.yml; also runs locally:

    python .github/scripts/osv_pub.py pubspec.lock
"""
import json
import re
import sys
import urllib.request

text = open(sys.argv[1], encoding="utf-8").read()
pkgs = re.findall(r'^  ([a-z0-9_]+):\n(?:    .*\n)*?    version: "([^"]+)"', text, re.M)
if not pkgs:
    sys.exit("no packages found in the lockfile -- the parser needs updating")

queries = [{"package": {"name": n, "ecosystem": "Pub"}, "version": v} for n, v in pkgs]
req = urllib.request.Request("https://api.osv.dev/v1/querybatch",
                             data=json.dumps({"queries": queries}).encode(),
                             headers={"Content-Type": "application/json"})
res = json.load(urllib.request.urlopen(req, timeout=60))
hits = [(pkgs[i], [v["id"] for v in r.get("vulns", [])])
        for i, r in enumerate(res["results"]) if r.get("vulns")]

print(f"{len(pkgs)} packages checked, {len(hits)} with advisories")
for (name, version), ids in hits:
    print(f"::error title=Vulnerable package::{name} {version}: {', '.join(ids)}")
sys.exit(1 if hits else 0)
