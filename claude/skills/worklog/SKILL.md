---
name: worklog
description: 1 日に何をしたかを、Claude Code のセッション・Chrome の閲覧履歴・Google カレンダーの会議メモ・GitHub から集めて要約し、Worklog のアーティファクト (1 日 1 件の DB) に書き込む。引数なしならまだ書いていない日を埋め、日付を渡せばその日を書き直す。毎朝 launchd から自動で動く。「昨日やったことを記録して」「worklog 埋めて」「先週の振り返り」「/worklog」「/worklog 2026-12-14 2026-12-18」で使う。
---

# Worklog

ユーザーがその日に何をしたかを、取り組みごとに短くまとめて Worklog のページの DB に書く。ページは 1 週間を 1 日 1 枚のカードで並べるので、週の振り返りもページで見る。

`<dir>` はこのファイルのあるフォルダ。`<scratch>` は作業用の一時フォルダ。

## 設定

`python3 <dir>/scripts/config.py` で読む (場所は `~/.config/worklog/config.json`)。項目の意味は `scripts/config.py` の `DEFAULTS` にある。設定ファイルはマシンごとに置き、リポジトリには入れない。

`exists` が false か `artifact_slug` が空なら、最初の準備をする。

1. `<dir>/page/index.html` を `publish_files` で新しいアーティファクトにする (title: `Worklog`, icon: `calendar`)。
2. `declare_capabilities` で `{"db": {"rules": [{"path": "days", "read": "view", "write": "owner"}]}}` を付ける。
3. `~/.config/worklog/config.json` に `artifact_slug` を書く (無ければ `{"artifact_slug": "..."}` だけで作る)。会社のマシンなら、業務のドメイン (`chrome.include_domains`) と GitHub の org (`github.owners`) を聞いて書く。

### ページを直すとき

ページの正は `<dir>/page/index.html`。アーティファクトはその写しなので、直すのは必ずこのファイルにする。

1. `read_artifact` でアーティファクトの今の版を読み、`page/index.html` と比べる。違えば (claude.ai 側で直された)、その差分を先に `page/index.html` に取り込む。
2. アーティファクトのコメントで直しを頼まれていれば、`read_all_comments` で読む。
3. `page/index.html` を直し、同じ slug に `publish_files` で載せ直す。

## 書き方の決まり

読み手は、1 週間後に事情を忘れた自分。前後の会話を知らなくても読めるように書く。

- 1 日の中は時系列でなく取り組みごとにまとめる。時刻は書かない。
- チケット番号・PR 番号・コミットの ID は書かない。PR の状態 (作成・マージ・approve・close) も書かない。それが何の話かを言葉で書く。
- 関数・クラス・テーブル・カラム・ファイルの名前など、コードの中の名前は書かない。それが何をするものかで言い換える。
- 1 行は 1 文で、「何ができるようにしたか」「何がわかったか」を書く。手段より結果を書く。
- 「やったこと」と「決めたこと」に同じことを二重に書かない。決めたことは `decide` にだけ書く。

| 読みづらい | 読みやすい |
| --- | --- |
| XX-123・XX-124 を A 側と B 側のチケットに分けた | A と B の作業が混ざっていたチケットを、担当ごとに分けた |
| handleRequest をミドルウェアにまとめた | リクエストを受ける側の共通の処理を 1 か所にまとめた |
| deleted_at・案2/案3 を壁打ちした | データを消すタイミングの案を比べ、どれにするかを相談して決めた |
| #456 のキャッシュの PR を見た | キャッシュの消し方を直す変更が、話した通りに直っているかを確かめた |
- 私用の閲覧・私用の予定 (飲み会・面談・個人のメモやメールなど) は載せない。
- 会議メモに出てくる他の人の進捗は、ユーザーの仕事に関係するものと、チームで決まったことだけに絞る。
- 設定の `exclude_notes` に書かれたものも載せない。
- 文章は短く言い切る。`simplify-doc` の決まりに従う。

## 手順

### 1. 書く日を決める

- 引数で日付 (1 つ、または開始日と終了日) が来たら、その範囲の作業日を書き直す。
- 引数が無ければ、まだ書いていない日を埋める。
  1. `db_list` (slug, collection: `days`) で書いてある日 (`id`) と、使ってきた取り組みの名前を読む。
  2. `python3 <dir>/scripts/collect.py --active <開始> <昨日>` で作業日を出す。開始は、書いてある最後の日の翌日と 14 日前の遅いほう。設定の `start_date` より前にはしない。書いてある日が 1 つも無ければ、開始は `start_date` (空なら 7 日前)。
  3. 作業日のうち、まだ書いていない日だけを書く。無ければ「書く日はありません」と返して終わる。

### 2. 材料を集める

```bash
python3 <dir>/scripts/collect.py <開始> <終了> > <scratch>/material.md
```

全部読む。日ごとに出る。

- Claude Code のセッション: プロジェクト・ブランチと、ユーザーの発言。末尾の括弧は jsonl のパス。結論が要るセッション (設計の相談・壁打ち・調べもの) は、その jsonl の最後のほうの assistant の発言も読み、何を決めたかを拾う。
- Chrome: 設定で絞ったドメインのページの題名。
- GitHub: 作った・閉じた PR とレビューした PR。状態は書かないが、何を触ったかの手がかりに使う。

### 3. 会議メモを読む

設定の `calendar` が true のときだけ。Google Calendar の `list_events` で期間の予定を取る (`startTime` は開始日の 00:00、`endTime` は終了日の翌日 00:00、`orderBy: startTime`)。

- 終日の予定、私用の予定、自分が辞退した予定は飛ばす。
- 添付 (`attachments`) の「Gemini によるメモ」「メモ - 「…」」の `fileUrl` から Docs の ID を取り、Google Docs の `read_doc` で読む。結果がファイルに保存されたら、要約だけを出す。

```bash
python3 <dir>/scripts/doc_summary.py <保存されたファイル> [...]
```

- 自動の書き起こしは固有名詞が崩れる。設定の `glossary` で読み替える。
- 出欠を返していない会議 (`responseStatus: needsAction`) は、出たかわからないので `note` に「出欠未返答」と書く。

カレンダーのコネクタが使えないときは、会議を空にして続け、最後にそう伝える。

### 4. 日ごとにまとめて書き込む

1 日を 1 件の文書 `days/<YYYY-MM-DD>` にする。

```json
{
  "date": "2026-12-14",
  "headline": "その日を一言で (何をした日か)",
  "topics": [{ "name": "取り組みの名前", "items": ["やったこと"] }],
  "decide": ["その日に決めたこと"],
  "meetings": [{ "name": "会議名", "note": "", "points": ["話したこと・決まったこと"] }],
  "quiet": false,
  "generated_at": "2026-12-15T09:00:00+09:00"
}
```

- `topics` の `name` は取り組み (機能・チケット・シリーズ) の名前。`db_list` で読んだ既存の名前があればそれに揃える (ページは名前ごとに色と日数を出す)。レビューや調べものは「レビュー・壁打ち」、dotfiles やスキルの手入れは「道具の手入れ」にまとめる。
- 1 つの取り組みの `items` は 1〜3 行。細かい経緯は書かない。
- 作業の記録がほとんど無い日は `quiet: true` にし、`headline` にそう書く。
- `db_write` の 1 回の呼び出しに、書く日を全部 `set` で入れる。すでにある日 (書き直し) は `db_list` で読んだ `version` を `ifVersion` に付ける。

### 5. 結果を残して返す

最後に、結果を 1 行で `~/.local/state/worklog/result-<今日の日付>` に書く (フォルダが無ければ作る)。自動実行はこのファイルで終わりを知る。

- 書けたとき・書く日が無かったとき: `ok <書いた日数> days`
- 途中で止まったとき: `error <理由>` (DB のツールが無い・コネクタが使えない など)

会話では、書いた日ごとの `headline` を表にし、ページの URL (`get_artifact` の `url`) を添える。

## 毎朝の自動実行

`bash <dir>/scripts/install-schedule.sh` で launchd に登録する。毎朝 8:00 (眠っていたら起きたとき) とログイン時に `scripts/run-daily.sh` が動き、その日まだ成功していなければ `/worklog` を 1 回実行する。アーティファクトの DB のツールは対話モードにしか無いので、`claude -p` ではなく、見えない tmux セッション `worklog` で対話モードの claude を起動し、結果のファイルが書かれたら閉じる。起動する場所は、フォルダの信頼の確認が済んでいる必要がある (既定はこのスキルを置いたリポジトリ。`WORKLOG_CWD` で変えられる)。ログは `~/.local/state/worklog/`。外すときは `install-schedule.sh --uninstall`。
