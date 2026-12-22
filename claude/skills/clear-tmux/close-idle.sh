#!/usr/bin/env bash
# 使っていない tmux の window を出す。--kill を付けると閉じる。
# 使っていない = 全ペインがシェルだけで butler-board にも出ておらず、最後の操作から IDLE_MIN 分以上たち、自分のいる window でも、attach 中のセッションで表示中の window でもない。
set -euo pipefail

IDLE_MIN=10
KILL=0
while [ $# -gt 0 ]; do
  case "$1" in
    --kill) KILL=1 ;;
    --idle-min) IDLE_MIN="$2"; shift ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
  shift
done

now=$(date +%s)
self_window=""
[ -n "${TMUX_PANE:-}" ] && self_window=$(tmux display-message -p -t "$TMUX_PANE" '#{window_id}')

busy=" "
while IFS=$'\t' read -r wid cmd board; do
  # butler-board に出ている pane (@cc_state / @cc_hidden / @cc_board が付いている) は、シェルに戻っていても残す
  if [ -n "$board" ]; then busy="$busy$wid "; continue; fi
  case "$cmd" in
    zsh|bash|sh|fish|-zsh|-bash) ;;
    *) busy="$busy$wid " ;;
  esac
done < <(tmux list-panes -a -F "#{window_id}	#{pane_current_command}	#{@cc_state}#{@cc_hidden}#{@cc_board}")

while IFS=$'\t' read -r wid target name attached active activity path; do
  [ "$wid" = "$self_window" ] && continue
  case "$busy" in *" $wid "*) continue ;; esac
  [ "$attached" != "0" ] && [ "$active" = "1" ] && continue
  idle=$(( (now - activity) / 60 ))
  [ "$idle" -lt "$IDLE_MIN" ] && continue
  printf '%s\t%s\t%s分\t%s\n' "$target" "$name" "$idle" "$path"
  [ "$KILL" = 1 ] && tmux kill-window -t "$wid"
done < <(tmux list-windows -a -F "#{window_id}	#{session_name}:#{window_index}	#{window_name}	#{session_attached}	#{window_active}	#{window_activity}	#{pane_current_path}")
