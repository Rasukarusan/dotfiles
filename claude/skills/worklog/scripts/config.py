#!/usr/bin/env python3
"""worklog の設定を読む。

場所: 環境変数 WORKLOG_CONFIG、無ければ ~/.config/worklog/config.json。
書いていない項目は DEFAULTS の値になる。単体で動かすと、合わせた結果を JSON で出す。
"""
import json
import os
import sys

DEFAULTS = {
    # 書き込む先のアーティファクト (page/index.html を公開したもの) の slug。
    "artifact_slug": "",
    # これより前の日は埋めない。
    "start_date": "",
    # Chrome の閲覧のうち、作業日に数える最小のページ数。
    "min_pages_for_active_day": 5,
    "chrome": {
        "profiles": ["Default"],
        # 正規表現。空なら全部のドメインを拾う。
        "include_domains": [],
        "exclude_domains": [],
        # 題名がこれに一致するページは拾わない (一覧画面・ログイン画面など)。
        "noise_titles": r"^(Pull requests|Sign in.*|ログイン|404.*|502 Bad Gateway|New Tab|新しいタブ)$",
    },
    "github": {
        "enabled": True,
        # 空なら全部の org・ユーザーの PR を拾う。
        "owners": [],
    },
    # Google カレンダーの会議メモ (Gemini のメモ) を読むか。
    "calendar": True,
    # 書き起こしで崩れる固有名詞の読み替え。{"崩れた形": "正しい形"}
    "glossary": {},
    # 要約に載せないものの追加 (自然文)。
    "exclude_notes": [],
}


def merge(base, over):
    out = dict(base)
    for k, v in over.items():
        out[k] = merge(base[k], v) if isinstance(v, dict) and isinstance(base.get(k), dict) else v
    return out


def path():
    return os.environ.get("WORKLOG_CONFIG") or os.path.expanduser("~/.config/worklog/config.json")


def load():
    p = path()
    if not os.path.exists(p):
        return DEFAULTS
    with open(p) as f:
        return merge(DEFAULTS, json.load(f))


if __name__ == "__main__":
    json.dump({"path": path(), "exists": os.path.exists(path()), **load()}, sys.stdout, ensure_ascii=False, indent=2)
    print()
