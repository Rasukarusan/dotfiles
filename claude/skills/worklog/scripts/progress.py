#!/usr/bin/env python3
"""今どの手順にいるかを、run-daily.sh が置く run.json の progress に書く。ページの更新アイコンの横に出る。

run-daily.sh から動いていないとき (会話から /worklog を呼んだとき) は run.json が無いので、何もしない。
使い方: progress.py <手順の番号> <やっていること>
"""
import json
import sys
from pathlib import Path

TOTAL = 6
run = Path.home() / ".local/state/worklog/run.json"
if run.exists():
    state = json.loads(run.read_text())
    state["progress"] = f"{sys.argv[1]}/{TOTAL} {' '.join(sys.argv[2:])}"
    tmp = run.with_suffix(".tmp")
    tmp.write_text(json.dumps(state, ensure_ascii=False) + "\n")
    tmp.replace(run)
