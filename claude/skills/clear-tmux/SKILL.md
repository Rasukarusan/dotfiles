---
name: clear-tmux
description: 使っていない tmux の window をまとめて閉じる。全ペインがシェル (zsh/bash) だけで、しばらく操作していない window が対象。Claude などのプログラムが動いている window は残す。「使ってない window 閉じて」「tmux 片付けて」「/clear-tmux」で使う。
---

`~/.claude/skills/clear-tmux/close-idle.sh` で対象を出し、閉じる。対象は次をすべて満たす window。

- 全ペインの前面がシェルだけ (Claude・エディタ・サーバーなどが動いていれば残す)
- butler-board に出ている pane (`@cc_state`・`@cc_hidden`・`@cc_board` のどれかが付いている) が無い
- 最後の操作から 10 分以上たっている (引数で分数を渡されたら `--idle-min <分>` にする)
- 自分 (`$TMUX_PANE`) のいる window でも、attach 中のセッションで表示中の window でもない

まず `--kill` なしで実行して対象を確かめ、続けて `--kill` を付けて閉じる。対象が無ければ閉じるものは無いと伝えて終える。

```bash
bash ~/.claude/skills/clear-tmux/close-idle.sh               # 対象を出すだけ
bash ~/.claude/skills/clear-tmux/close-idle.sh --kill        # 閉じる
```

出力は `セッション:番号  window名  放置時間  ディレクトリ` の TSV。閉じた window を表にして報告する。
