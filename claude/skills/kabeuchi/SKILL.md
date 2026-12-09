---
name: kabeuchi
description: 指定した PR (ブランチ名・PR 番号・PR の URL) について、新しい Claude のセッションをそのブランチの worktree で立て、PR の中身を掴んだ状態で壁打ちを始める。butler の中で「/kabeuchi feature/BD-779/cancel-sent-invitations」と打って使う。
disable-model-invocation: true
---

引数に `--here` があれば「壁打ちを始める」に従う。無ければ「新しいセッションに任せる」に従う。

## 新しいセッションに任せる

`mcp__butler-board__start_task` を、task を `/kabeuchi --here <引数>` にして呼ぶ。返ってきた pane ID と、どの PR の壁打ちを任せたかを 1 行で伝えて終える。自分では PR を読まない。

`mcp__butler-board__start_task` が無い (butler の外) ときは、このセッションで「壁打ちを始める」に従う。

## 壁打ちを始める

`--here` を除いた引数 (ブランチ名・PR 番号・PR の URL) の PR について、ユーザーと設計・仕様・実装方針を話し合う。

### 1. PR のブランチの worktree に移る

1. PR のリポジトリを決める。今のディレクトリのリポジトリで `gh pr view "<引数>" --json number,headRefName` が通ればそこを使う。通らず、引数に `BD-` を含むなら `~/any/Clonos` を使う。どちらでもなければ、リポジトリが分からないことを伝えて終える。
2. `git -C <リポジトリ> worktree list` にそのブランチの worktree があれば、そこを使う。無ければ `git fetch origin <ブランチ>` してから、`${GIT_WORKTREE_ROOT:-$HOME/worktree}/<リポジトリ名>/<ブランチ名の / を - にしたもの>` に `git worktree add` する。
3. `cd` スキルの手順で作業ディレクトリをその worktree に移す。移せなければ、以降は `git -C` と絶対パスで読む。

### 2. PR の中身を掴む

```bash
gh pr view <PR 番号> --json number,title,url,body,baseRefName,headRefName,files,reviews,comments
git diff "origin/<baseRefName>...HEAD" --stat
git diff "origin/<baseRefName>...HEAD"
```

ブランチ名に Jira のチケット番号 (例: `BD-779`) があれば、そのチケットの概要も読む。差分だけで分からない処理は周りのコードも読む。

### 3. 要点を出して待つ

次の 3 つだけを短く出して、ユーザーの話を待つ。

- この PR が何をするか (2〜3 行)
- 主な変更点 (箇条書き)
- 話し合う価値がありそうな論点 (設計の分かれ目・仕様の曖昧な点・懸念。3 つまで)

壁打ちの間は、聞かれたことに意見と理由で答え、賛成できないときはそう言う。コードの変更・コミット・push・PR やチケットへの書き込みは、ユーザーが頼んだときだけ行う。
