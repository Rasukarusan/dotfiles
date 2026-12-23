#!/usr/bin/env bash
# 標準入力のシナリオ JSON を template.html に差し込み、ブラウザで開く。
# 使い方: build.sh <英小文字の短い名前> [--no-open] < scenario.json
set -euo pipefail
name="${1:?名前を渡してください}"
[[ "$name" =~ ^[a-z0-9-]+$ ]] || { echo "名前は英小文字・数字・ハイフンだけにしてください" >&2; exit 1; }
dir="$(cd "$(dirname "$0")" && pwd)"
out="$HOME/.cache/tejun-3d-html/$name.html"
mkdir -p "$(dirname "$out")"
python3 -c '
import json, os, sys
template, out = sys.argv[1:]
sc = json.load(sys.stdin)
places = {p["id"] for p in sc["places"]}
boxes = {b["id"] for b in sc.get("boxes", [])}
actors = {a["id"] for a in sc["actors"]}
roles = {r["id"] for r in sc.get("roles", [])}
def check(ok, msg):
    if not ok:
        sys.exit("シナリオの誤り: " + msg)
for b in sc.get("boxes", []):
    check(b["place"] in places, "box %s の place" % b["id"])
for m in sc["modes"]:
    pieces = {p["id"] for s in m["steps"] for p in s.get("pieces", [])}
    for s in m["steps"]:
        where = "%s / %s: " % (m["name"], s["title"])
        for p in s.get("pieces", []):
            check(p["actor"] in actors, where + "actor " + p["actor"])
            for k in ("at", "from"):
                check(k not in p or p[k] in places | boxes, where + k + " " + str(p.get(k)))
        for g in s.get("messages", []):
            check({g["from"], g["to"]} <= places | boxes, where + "messages の from / to")
        for l in s.get("links", []):
            check({l["from"], l["to"]} <= set(s.get("show", places)) & places, where + "links の from / to")
        check(set(s.get("show", [])) <= places, where + "show")
        check("who" not in s or s["who"] in roles, where + "who")
        for c in s.get("callouts", []):
            check(c["on"] in places | boxes | pieces, where + "callouts の on " + c["on"])
icons = json.load(open(os.path.join(os.path.dirname(template), "assets/icons.json")))
names = {"user", "squares-four", "envelope-simple", "terminal-window", "list-checks"} | {x["model"] for x in sc["places"] + sc.get("boxes", []) + sc["actors"] + sc.get("roles", []) if "model" in x}
for n in names:
    check(n in icons, "model " + n)
data = json.dumps(sc, ensure_ascii=False).replace("</", "<\\/")
html = open(template, encoding="utf-8").read().replace("/*SCENARIO*/null", data).replace("/*ICONS*/null", json.dumps({n: icons[n] for n in sorted(names)}))
open(out, "w", encoding="utf-8").write(html)
' "$dir/template.html" "$out"
[[ "${2:-}" == "--no-open" ]] || open "$out"
echo "$out"
