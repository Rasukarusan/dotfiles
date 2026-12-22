---
name: terraform-aws-diagram-html
description: PR やブランチの Terraform の差分 (.tf・.tfvars) から、AWS の構成図を draw.io の XML と、手元で見る HTML のプレビューで作る。この PR で作るもの・既存や別 PR のもの・まだ無いものを描き分け、番号にホバーすると流れの説明が出る。「この PR の構成図を作って」「Terraform の変更を図にして」「AWS の構成図にして」で使う。
---

PR の Terraform の差分から AWS の構成図を作る。出力は 2 つ。

- `<name>.drawio`: 本体。draw.io で開くと AWS のアイコンで描かれる。
- `<name>.preview.html`: 手元で見る簡易版。アイコンは色付きの四角と名前で代わりにする。draw.io が無くても見られる。

図の決まりは awslabs/agent-plugins の aws-architecture-diagram スキルに沿う。アイコン名の一覧 (`third_party/awslabs/aws4-shapes.json`) はそこから借りている。

## 禁止事項

- 図の XML を `app.diagrams.net` に載せない (URL に入れて開くのも含む)。インフラの構成が外部の Web アプリとブラウザの履歴に残る。
- awslabs のプラグインのスクリプト・フック・MCP サーバーは使わない。必要な部品はこのスキルにある。
- 凡例のサイドバーを付けない。番号の説明はバッジのツールチップに出す。

## 手順

### 1. 差分から何ができるかを確かめる

- 差分の .tf を読む。.tfvars など値だけの差分は、その値を使う resource まで読んで、実際にできるものを確かめる。
- 手元のリポジトリが古いときは `git show origin/main:<path>` で読む。手元のブランチは動かさない。
- `aws` コマンドや `terraform` は実行しない。図は差分と PR の本文だけから作る。

### 2. 描くものを 3 つに分ける

| 分類 | `service()` の引数 | 見た目 |
|--|--|--|
| この PR で作る | (なし) | カテゴリの色・実線 |
| 既存・別 PR | `existing=True` | 灰色・破線 |
| まだ無い (後の PR) | `future=True` | 白・点線。矢印も `edge(..., future=True)` |

サブタイトルに、この 3 つの見分け方を書く。

### 3. 生成スクリプトを書いて流す

生成スクリプトは scratchpad に書く。社内の ID が入るので dotfiles には置かない。

```python
import sys
from drawlib import service, edge, badge, text, group, title, legend, write

title("タイトル", "リポジトリ PR #N ・ リージョン ・ 実線 = この PR / 破線 = 既存・別 PR / 点線 = まだ無い")
group("acct-a", "アカウント A", "account", 50, 150, 640, 780)
service("sns", "Topic", "integration", 160, 470, "sns", "Amazon SNS", ["トピック名"], existing=True)
service("sqs", "Queue", "integration", 560, 470, "sqs", "Amazon SQS", ["キュー名", "補足"])
edge("e1", "sns", "sqs", "購読", exit=(1, 0.5), entry=(0, 0.5), ly=-14)
badge(1, 300, 460)
legend([("見出し", "説明")], "apply の順", "1. ...<br>2. ...", 70, 950, 500, 110)
write(sys.argv[1], 1580, 1080)
```

```bash
SKILL=~/.claude/skills/terraform-aws-diagram-html/scripts
PYTHONPATH=$SKILL python3 gen.py out.drawio
python3 -I $SKILL/validate.py out.drawio
python3 -I $SKILL/preview_html.py out.drawio out.preview.html
```

- `legend()` の steps は、同じ番号の `badge()` のツールチップになる。最後の 4 つの数は補足 (apply の順など) を置く枠の位置。
- `validate.py` がエラーを出したら直して流し直す。
- `resource=False` は awslabs の一覧で resources に入っているアイコン (`queue`・`policy`・`role` など) に付ける。

### 4. 見た目を確かめて開く

ヘッドレスの Chrome でプレビューを撮り、線とラベルの重なりを確かめる。ツールチップは `show(document.querySelectorAll(".badge")[i])` を足したコピーを撮ると見られる。

```bash
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --hide-scrollbars \
  --window-size=1600,1100 --screenshot=shot.png "file://$PWD/out.preview.html"
```

直したら `open -a "Google Chrome" out.preview.html` で開く。

## 図の決まり

- アイコン名は `aws4-shapes.json` にあるものだけを使う。名前を作らない。
- 48x48 のアイコンを 120x120 のカテゴリの枠に入れる。枠のラベルはカテゴリ (Queue・Compute など)、アイコンのラベルはサービス名と斜体の補足。
- 矢印はアイコンにつなぐ (枠ではなく)。間に別の枠があるときは `pts` で迂回させる。
- 番号バッジは矢印の始点の近くに置く。
- 枠どうしの間隔は横 180px・縦 120px を目安にする。
