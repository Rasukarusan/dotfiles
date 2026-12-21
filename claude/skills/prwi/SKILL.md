---
name: prwi
description: PR のブランチの worktree に移って /is-best を実行する。手で打ったときは、今のペインを分割した新しいペインで prwi コマンドを実行し、今のペインを閉じる。butler の worker では、ペインを分割せず同じセッションで worktree に移って /is-best を実行する。「prwi 1213」「/prwi <PR の URL>」で使う。
---

`$TMUX_PANE` が空 (tmux の外) なら、ペインを開けないことを伝えて終える。

次の出力に、1 列目が `workers` の行か 2 列目が `1` の行があれば、butler の worker として動いている。ボードで表示すると worker のペインは執事 (`@cc_board` の付いたペイン) の window に移るので、セッション名だけでは決めない。

```bash
tmux list-panes -t "$TMUX_PANE" -F '#{session_name} #{@cc_board}'
```

## worker のとき

ペインを分割・クローズしない。pane ID が変わるとボードから追えなくなるため。

1. ブランチを決める。引数が PR の URL か番号なら `gh pr view <引数> --json headRefName -q .headRefName` で引き、それ以外はブランチ名として使う。引数が無ければ、PR を指定してほしいと伝えて終える。リポジトリは今の作業ディレクトリのもの。
2. `git worktree list` にそのブランチの worktree があれば使う。無ければ `${GIT_WORKTREE_ROOT:-$HOME/worktree}/<リポジトリ名>/<ブランチ名の / を - に置換>` に作る。ローカルにブランチが無ければ先に `git fetch origin <ブランチ>` する。
3. `cd` スキルの手順で、作業ディレクトリをその worktree に移す。移せなければそこで終える。
4. `/is-best` を実行する。Skill で呼べなければ `~/.claude/skills/is-best/SKILL.md` を読んで従う。

## worker でないとき

引数 (PR 番号・PR の URL・ブランチ名。無ければ空) をそのまま `prwi` に渡す。引数が無ければ、新しいペインで fzf の PR 選択が開く。

`prwi` は対話シェルの alias なので、`split-window` にコマンドとして渡さず `send-keys` で打つ。新しいペインは今の Claude のペインと同じディレクトリで開く。

打ち込んだら、最後に今の Claude のペインだけを閉じる。同じ window の他のペイン (ser など) は閉じない。閉じるとこの会話は終わるので、閉じるコマンドの前に何をしたかを一言だけ書く。

```bash
dir=$(tmux display-message -p -t "$TMUX_PANE" '#{pane_current_path}')
p=$(tmux split-window -P -F '#{pane_id}' -t "$TMUX_PANE" -c "$dir")
tmux send-keys -t "$p" -l "prwi <引数>"
tmux send-keys -t "$p" Enter
tmux kill-pane -t "$TMUX_PANE"
```
