#!/usr/bin/env python3
"""指定した日の材料 (Claude Code のセッション・Chrome の閲覧履歴・GitHub) を日ごとにまとめて出力する。

使い方:
  collect.py <開始日> [終了日]      材料を Markdown で出す (YYYY-MM-DD。日付はローカル時刻)
  collect.py --active <開始日> <終了日>  材料が 1 件でもある日を 1 行 1 日で出す

拾う範囲は設定ファイル (config.py を参照) で決める。
"""
import collections
import datetime as dt
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(__file__))
from config import load  # noqa: E402

HOME = os.path.expanduser("~")
TZ = dt.datetime.now().astimezone().tzinfo
CFG = load()
INCLUDE = re.compile("|".join(CFG["chrome"]["include_domains"])) if CFG["chrome"]["include_domains"] else None
EXCLUDE = re.compile("|".join(CFG["chrome"]["exclude_domains"])) if CFG["chrome"]["exclude_domains"] else None
NOISE = re.compile(CFG["chrome"]["noise_titles"]) if CFG["chrome"]["noise_titles"] else None
OWNERS = CFG["github"]["owners"]
SKIP_BRANCHES = {"HEAD", "main", "master", "develop"}


def parse_ts(s):
    return dt.datetime.fromisoformat(s.replace("Z", "+00:00")).astimezone(TZ)


def text_of(content):
    if isinstance(content, list):
        content = " ".join(x.get("text", "") for x in content if isinstance(x, dict) and x.get("type") == "text")
    return " ".join(content.split()) if isinstance(content, str) else ""


def claude_sessions(start, end):
    """日ごとに (プロジェクト, ブランチ, 発言の一覧, jsonl のパス) を返す。"""
    root = os.path.join(HOME, ".claude", "projects")
    since = dt.datetime.combine(start, dt.time(), TZ).timestamp()
    by_day = collections.defaultdict(list)
    for proj in os.listdir(root):
        pdir = os.path.join(root, proj)
        if not os.path.isdir(pdir):
            continue
        label = proj.replace("-Users-" + os.path.basename(HOME) + "-", "")
        for name in os.listdir(pdir):
            path = os.path.join(pdir, name)
            if not name.endswith(".jsonl") or os.path.getmtime(path) < since:
                continue
            branches, msgs = set(), collections.defaultdict(list)
            with open(path, errors="ignore") as f:
                for line in f:
                    try:
                        d = json.loads(line)
                    except ValueError:
                        continue
                    b = d.get("gitBranch")
                    if b and b not in SKIP_BRANCHES:
                        branches.add(b)
                    if d.get("type") != "user" or d.get("isSidechain") or d.get("isMeta") or not d.get("timestamp"):
                        continue
                    c = text_of(d.get("message", {}).get("content"))
                    if not c or c.startswith(("<", "Another Claude", "Stop hook", "[Request", "This session is being", "[Image")):
                        continue
                    if c.startswith("Base directory for this skill"):
                        skill = c.split("/skills/")[1].split()[0] if "/skills/" in c else "skill"
                        arg = c.split("ARGUMENTS:")[1] if "ARGUMENTS:" in c else (c.split("引数:")[1] if "引数:" in c else "")
                        c = f"/{skill} {arg.strip()}"
                    # このスキル自身を自動で動かしたセッションは材料にしない。
                    if c.startswith("/worklog"):
                        msgs.clear()
                        break
                    day = parse_ts(d["timestamp"]).date()
                    if start <= day <= end:
                        msgs[day].append(c[:160])
            for day, ms in msgs.items():
                by_day[day].append((label, ",".join(sorted(branches))[:100], ms, path))
    return by_day


def domain_ok(url):
    m = re.match(r"https?://([^/]+)", url)
    domain = m.group(1) if m else ""
    if not domain or (EXCLUDE and EXCLUDE.search(domain)) or (INCLUDE and not INCLUDE.search(domain)):
        return False
    # GitHub は個人のリポジトリやログインの画面も通るので、owners を決めていればその中だけを拾う。
    if domain == "github.com" and OWNERS:
        return any(url.startswith(f"https://github.com/{o}/") for o in OWNERS)
    return True


def chrome_history(start, end):
    by_day = collections.defaultdict(list)
    seen = set()
    for profile in CFG["chrome"]["profiles"]:
        src = os.path.join(HOME, "Library/Application Support/Google/Chrome", profile, "History")
        if not os.path.exists(src):
            continue
        tmp = tempfile.mkdtemp()
        db = os.path.join(tmp, "History")
        shutil.copy(src, db)
        con = sqlite3.connect(db)
        offset = dt.datetime.now(TZ).utcoffset().total_seconds()
        rows = con.execute(
            """SELECT date(v.visit_time/1000000-11644473600+?,'unixepoch') d, u.url, u.title
               FROM visits v JOIN urls u ON u.id = v.url
               WHERE d BETWEEN ? AND ? ORDER BY v.visit_time""",
            (offset, start.isoformat(), end.isoformat()),
        ).fetchall()
        con.close()
        shutil.rmtree(tmp)
        for d, url, title in rows:
            if not domain_ok(url):
                continue
            t = re.sub(r"\s+", " ", title or "").strip()
            t = re.sub(r" · Pull Request #\d+ · .*$", "", t)
            if not t or (NOISE and NOISE.match(t)) or (d, t) in seen:
                continue
            seen.add((d, t))
            by_day[dt.date.fromisoformat(d)].append(t[:110])
    return by_day


def gh(args):
    try:
        out = subprocess.run(["gh", *args], capture_output=True, text=True, timeout=120, check=True).stdout
        return json.loads(out or "[]")
    except Exception:
        return []


def github(start, end):
    by_day = collections.defaultdict(list)
    if not CFG["github"]["enabled"] or not shutil.which("gh"):
        return by_day
    me = subprocess.run(["gh", "api", "user", "--jq", ".login"], capture_output=True, text=True).stdout.strip()
    owner_flags = [f"--owner={o}" for o in OWNERS]
    rng = f"{start.isoformat()}..{end.isoformat()}"
    fields = "number,title,repository,createdAt,closedAt"
    for kind, flag, key in (("作成", "--created", "createdAt"), ("close/マージ", "--closed", "closedAt")):
        for pr in gh(["search", "prs", "--author=@me", *owner_flags, flag, rng, "--limit", "100", "--json", fields]):
            day = parse_ts(pr[key]).date()
            if start <= day <= end:
                by_day[day].append(f"{kind}: {pr['repository']['name']}#{pr['number']} {pr['title']}")
    since = (start - dt.timedelta(days=1)).isoformat()
    for pr in gh(["search", "prs", "--reviewed-by=@me", *owner_flags, f"--updated=>={since}", "--limit", "100", "--json", "number,title,repository,author"]):
        repo = pr["repository"]["nameWithOwner"]
        reviews = gh(["api", f"repos/{repo}/pulls/{pr['number']}/reviews?per_page=100"])
        days = {parse_ts(r["submitted_at"]).date() for r in reviews if r.get("user", {}).get("login") == me and r.get("submitted_at")}
        for day in sorted(days):
            if start <= day <= end:
                by_day[day].append(f"レビュー: {pr['repository']['name']}#{pr['number']} {pr['title']} (@{pr['author']['login']})")
    return by_day


def days(start, end):
    day = start
    while day <= end:
        yield day
        day += dt.timedelta(days=1)


def main():
    args = sys.argv[1:]
    active = args[:1] == ["--active"]
    if active:
        args = args[1:]
    if not args:
        sys.exit(__doc__)
    start = dt.date.fromisoformat(args[0])
    end = dt.date.fromisoformat(args[1]) if len(args) > 1 else start
    sessions, chrome = claude_sessions(start, end), chrome_history(start, end)

    if active:
        # 1 日に閲覧が数件だけの日 (休日にちょっと開いた等) は作業日に数えない。
        for day in days(start, end):
            if sessions.get(day) or len(chrome.get(day, [])) >= CFG["min_pages_for_active_day"]:
                print(day.isoformat())
        return

    prs = github(start, end)
    wd = "月火水木金土日"
    print(f"# 材料 {start} 〜 {end}\n")
    for day in days(start, end):
        print(f"\n## {day.isoformat()} ({wd[day.weekday()]})\n")
        print("### Claude Code のセッション")
        for label, branches, ms, path in sorted(sessions.get(day, [])):
            print(f"- [{label}] {branches}  ({path})")
            for m in ms[:12]:
                print(f"    - {m}")
            if len(ms) > 12:
                print(f"    - …ほか {len(ms) - 12} 件。最後: {ms[-1]}")
        print("\n### Chrome")
        for t in chrome.get(day, [])[:120]:
            print(f"- {t}")
        print("\n### GitHub")
        for t in prs.get(day, []):
            print(f"- {t}")


if __name__ == "__main__":
    main()
