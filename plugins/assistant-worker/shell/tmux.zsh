# `t` for the assistant-worker plugin: one tmux session per folder, with `assistant` started in it.
# Loaded by claude-pair.zsh (same folder), so sourcing that one file gives you assistant, worker and t.
#
# t: finds an existing session by folder (session_path == $PWD, whatever it is called) and
# attaches/switches to it; with several, prefers the one named after the folder, else the most
# recently active. Otherwise creates one named after the folder (. and : become -, -2/-3.. if
# that name is taken by another folder) and starts `assistant` in its first window. First, kills
# any other session that is not attached and has lost its folder (deleted worktree). Idle
# sessions are never killed. Kills show in the tmux status line for 8s, and go to
# ${XDG_STATE_HOME:-~/.local/state}/t-killed.log with a `claude --resume` line for each Claude
# that was running (`tlog` shows it).

# _t_find <folder> <preferred-name>: prints the existing session whose folder is <folder>
_t_find() {
    local a s p best= besta=0
    tmux list-sessions -F '#{session_activity}	#{session_name}	#{session_path}' 2>/dev/null | {
        while IFS=$'\t' read -r a s p; do
            [[ $p == $1 ]] || continue
            [[ $s == $2 ]] && { best=$s; break; }
            (( a > besta )) && { best=$s; besta=$a; }
        done
        print -r -- $best
    }
}
t() {
    (( $+commands[tmux] )) || { print -u2 "t: tmux is not installed (e.g. brew install tmux)"; return 1; }
    local name=${PWD:t} found n=2 s p att why pane c info log=${XDG_STATE_HOME:-~/.local/state}/t-killed.log
    local -a killed
    name=${name//[.:]/-}
    tmux list-sessions -F '#{session_name}	#{session_path}	#{session_attached}' 2>/dev/null |
        while IFS=$'\t' read -r s p att; do
            [[ $s == $name ]] && continue
            (( att == 0 )) || continue
            [[ -d $p ]] && continue
            why="folder gone"
            # how to get each Claude back: its pid is a child of a pane's shell
            info=""
            for pane in $(tmux list-panes -s -t "=$s" -F '#{pane_pid}'); do
                for c in $(pgrep -P $pane 2>/dev/null); do
                    (( $+commands[jq] )) && [[ -r ~/.claude/sessions/$c.json ]] || continue
                    info+="    $(jq -r '"\(.name // "-"): cd \(.cwd) && claude --resume \(.sessionId)"' ~/.claude/sessions/$c.json)"$'\n'
                done
            done
            tmux kill-session -t "=$s" || continue
            killed+=("$s")
            mkdir -p ${log:h} && print -rn -- "$(date '+%F %T')  $s  ($why, $p)"$'\n'"$info" >> $log
        done
    found=$(_t_find "$PWD" "$name")
    if [[ -n $found ]]; then
        name=$found
    else
        local base=$name
        while tmux has-session -t "=$name" 2>/dev/null; do name=$base-$((n++)); done
        tmux new-session -d -s "$name" -c "$PWD" || return
        tmux send-keys -t "=$name:" assistant Enter
    fi
    # attach blocks, so post the notice from the background once the client is up
    (( $#killed )) && { sleep 0.7; tmux display-message -d 8000 "t: killed ${(j:, :)killed} (folder gone) · tlog"; } &!
    if [[ -n $TMUX ]]; then tmux switch-client -t "=$name"; else tmux attach -t "=$name"; fi
}
tlog() { tail -n ${1:-20} ${XDG_STATE_HOME:-~/.local/state}/t-killed.log 2>/dev/null || echo "nothing killed yet"; }
