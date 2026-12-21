#!/usr/bin/env python3
"""Google Docs の read_doc の結果 (JSON のファイル) から、題名と Gemini のメモの要約部分を取り出す。

使い方: doc_summary.py <read_doc の結果のファイル> [...]
要約の後ろに続く「詳細」「推奨される次のステップ」と文字起こしは出さない。
"""
import json
import re
import sys


def texts(node):
    if isinstance(node, dict):
        if "textRun" in node:
            yield node["textRun"].get("content", "")
        for v in node.values():
            yield from texts(v)
    elif isinstance(node, list):
        for v in node:
            yield from texts(v)


for path in sys.argv[1:]:
    raw = open(path).read()
    data = json.loads(raw)
    content = data.get("content", data)
    body = "".join(texts(content.get("tabs", content)))
    lines = [l.strip() for l in body.splitlines() if l.strip()]
    out = []
    for l in lines:
        if re.match(r"^(詳細|推奨される次のステップ|次のステップ|文字起こし)$", l):
            break
        if "アンケートに回答して" in l:
            continue
        out.append(l)
    print(f"######## {content.get('title', path)}")
    print("\n".join(out)[:2000])
    print()
