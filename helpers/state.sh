#!/usr/bin/env bash
# Each session says what its Claude is doing: working, waiting on you,
# done, done with background work still running, or stopped — a turn you
# broke off with escape. Claude says most of
# it itself, through hooks it runs at those moments, and each hook stores
# the word on the session's tmux options; the title bar and tmux's status
# line show it, see title.sh. The hooks are handed to Claude as it starts,
# so the server keeps no settings for them, and they join any hooks of the
# user's or a project's own rather than replace them. They always
# succeed, and print nothing — Claude reads what a hook prints — but for
# one line as a session starts, naming its files folder, when the config
# asks for one (see session_files_note). Sourced, never executed.
#
# When a turn is over, no hook can say. The Stop hooks run as a turn
# reaches its end, but another Stop hook — the user's or a project's — may
# run for minutes after ours, or send Claude back to work; a message sent
# while Claude was busy starts the moment the turn ends, with no hook of
# its own; and a turn broken off with escape runs no hook at all. What
# does show it is the screen: while Claude works, its spinner redraws the
# window every moment, never a second apart, and idle, it is redrawn every
# ten seconds or so at most. So while the session is working, a watch
# looks at when its window last changed, and once it has been still this
# many seconds, the turn is over: done if a Stop hook has run since the
# last work, stopped if not, or if the transcript says it was broken off.
QUIET_SECONDS=5

# A turn can end while work it started still runs in the background: an
# agent, a command, a monitor — Claude's own or one an agent started. The turn is over all the
# same — you can write, and the session is not working on you — but Claude
# may take up their results by itself when they finish. So the session
# reads as background until then, however still its screen, and done once
# it all has finished; when Claude takes the results up, its hooks make it
# working again. Each Stop hook is told what still runs, and all of it
# counts: a command that never ends, a server say, holds the session in
# background for as long as it runs. Whether it all still runs is then asked of the thing
# itself, not of a clock, since a command may rightly run for hours: a
# command runs for as long as a process holds its output file
# open, and an agent for as long as its transcript keeps being written —
# at least once in this many minutes, since a command it waits on is cut
# off after ten. Something killed with no hook to say so thus lets go of
# the session as soon as it is gone.
AGENT_QUIET_MINUTES=15

# The tmux options, all on the session, never global, so each session
# shows its own Claude and no other: the word; whether a Stop hook has run
# since the last work; the transcript, as the Stop hook was told it; the
# watch's process, so a hook starts one only where none runs; the
# background commands and monitors still running at the last stop, by id; and when a Stop hook last
# found background work running, empty when it found none.
STATE_OPTION='@claude'
STOP_OPTION='@claude_stop'
TRANSCRIPT_OPTION='@claude_transcript'
WATCH_OPTION='@claude_watch'
SHELLS_OPTION='@claude_shells'
BACKGROUND_OPTION='@claude_background'

# What every hook starts with: the session Claude runs in, which tmux
# names in the environment of everything started inside it. Outside tmux
# there is nothing to tell.
HOOK_START='[ -n "$TMUX_PANE" ] || exit 0; P="$TMUX_PANE"'

# What Claude hands the hook, in $i, and whether it came from one of its
# agents rather than Claude itself: an agent's hooks carry its id.
READ_INPUT='i="$(cat)"'
FROM_AGENT='printf %s "$i" | grep -Eq '"'"'"agent_id": *"'"'"''

# Reads what a Stop hook is told still runs: an agent, a command or a
# monitor, and the time is stored, with the commands' and monitors' ids;
# nothing, and both are cleared.
NOTE_BACKGROUND='r="$(printf %s "$i" | grep -o '"'"'"id": *"[^"]*", *"type": *"[^"]*", *"status": *"running"'"'"')"; b=""
x="$(printf %s "$r" | grep -E '"'"'"type": *"(shell|monitor)"'"'"' | sed '"'"'s/^"id": *"\([^"]*\)".*/\1/'"'"' | tr "\n" " ")"
if [ -n "$x" ]; then b=1; tmux set-option -t "$P" '"$SHELLS_OPTION"' "$x" >/dev/null 2>&1
else tmux set-option -u -t "$P" '"$SHELLS_OPTION"' >/dev/null 2>&1; fi
printf %s "$r" | grep -q '"'"'"type": *"subagent"'"'"' && b=1
if [ -n "$b" ]; then tmux set-option -t "$P" '"$BACKGROUND_OPTION"' "$(date +%s)" >/dev/null 2>&1
else tmux set-option -u -t "$P" '"$BACKGROUND_OPTION"' >/dev/null 2>&1; fi'

# Stores the word in $s.
SET_STATE='tmux set-option -t "$P" '"$STATE_OPTION"' "$s" >/dev/null 2>&1'

# Whether the turn in transcript $t was broken off: its last message is
# the one Claude records when you press escape mid-turn. What follows a
# message in the transcript is bookkeeping, and is passed over.
INTERRUPTED_TEST='tail -n 30 "$t" 2>/dev/null | grep '"'"'^{"parentUuid"'"'"' | grep -v '"'"'"type":"system"'"'"' | tail -n 1 | grep -qF "[Request interrupted by user"'

# Whether background work the last Stop hook found still runs: a command
# or a monitor, its output file, tasks/<id>.output, still open in
# Claude or a process under it — and when tmux cannot name Claude's
# process this once, it is taken to run, since the next round asks again; or an agent whose transcript, beside the
# session's own, was written lately. Linux names a process's open files
# under /proc; elsewhere lsof does.
BACKGROUND_TEST='{ x="$(tmux show-options -v -t "$P" '"$SHELLS_OPTION"' 2>/dev/null)"; h=""
  if [ -n "$x" ]; then
    q="$(tmux display-message -p -t "$P" "#{pane_pid}" 2>/dev/null)"; k="$q"; [ -n "$q" ] || h=1
    for n in 1 2 3; do q="$(for c in $q; do pgrep -P "$c"; done 2>/dev/null)"; k="$k $q"; done
    o="$(for c in $k; do ls -l "/proc/$c/fd" 2>/dev/null || lsof -Fn -p "$c" 2>/dev/null; done)"
    for c in $x; do case "$o" in *"/$c.output"*) h=1;; esac; done
  fi
  [ -n "$h" ] || { t="$(tmux show-options -v -t "$P" '"$TRANSCRIPT_OPTION"' 2>/dev/null)"
    [ -n "$t" ] && [ -n "$(find "${t%.jsonl}/subagents" -name "*.jsonl" -mmin -'"$AGENT_QUIET_MINUTES"' 2>/dev/null | head -n 1)" ]; }; }'

# The watch, every two seconds for as long as the session is working or
# its background work runs. It ends by itself the moment the session is
# anything else, or gone. A turn broken off reads as stopped whatever
# still runs: you broke it off, so it is yours either way.
WATCH_LOOP='while sleep 2; do
  c="$(tmux show-options -v -t "$P" '"$STATE_OPTION"' 2>/dev/null)"
  case "$c" in working|background) ;; *) break;; esac
  a="$(tmux display-message -p -t "$P" "#{window_activity}" 2>/dev/null)"; [ -n "$a" ] || break
  [ "$c" = background ] || [ $(($(date +%s) - a)) -ge '"$QUIET_SECONDS"' ] || continue
  s=stopped
  if [ "$(tmux show-options -v -t "$P" '"$STOP_OPTION"' 2>/dev/null)" = 1 ]; then
    s=done; t="$(tmux show-options -v -t "$P" '"$TRANSCRIPT_OPTION"' 2>/dev/null)"
    if '"$INTERRUPTED_TEST"'; then s=stopped; fi
  fi
  if [ "$s" = done ] && [ -n "$(tmux show-options -v -t "$P" '"$BACKGROUND_OPTION"' 2>/dev/null)" ] && '"$BACKGROUND_TEST"'; then s=background; fi
  [ "$s" = "$c" ] || '"$SET_STATE"'
  [ "$s" = background ] || break
done'

# Starts the watch unless one already runs. It lets go of Claude's output
# at once, so the hook returns as soon as it has started it: the
# redirections are on the subshell that is put in the background, and on
# nothing around it, which would keep the hook's output open as long.
ENSURE_WATCH='w="$(tmux show-options -v -t "$P" '"$WATCH_OPTION"' 2>/dev/null)"
if [ -z "$w" ] || ! kill -0 "$w" 2>/dev/null; then
  ( '"$WATCH_LOOP"' ) </dev/null >/dev/null 2>&1 &
  tmux set-option -t "$P" '"$WATCH_OPTION"' "$!" >/dev/null 2>&1
fi'

# Work: the word, a Stop hook no longer the last thing seen, and the watch.
# An agent's work leaves the Stop hook be: Claude's own turn ended all the
# same, and what the agents do holds the session working only as long as
# it runs.
WORK_BODY='s=working; '"$SET_STATE"'
'"$FROM_AGENT"' || tmux set-option -t "$P" '"$STOP_OPTION"' 0 >/dev/null 2>&1
'"$ENSURE_WATCH"'
exit 0'
WORK="$HOOK_START"'; '"$READ_INPUT"'
'"$WORK_BODY"



# A Stop hook: the turn may be ending, which the watch will tell. Until
# then the session stays working.
STOP="$HOOK_START"'; '"$READ_INPUT"'
t="$(printf %s "$i" | sed -n '"'"'s/.*"transcript_path": *"\([^"]*\)".*/\1/p'"'"')"
'"$NOTE_BACKGROUND"'
s=working; '"$SET_STATE"'
tmux set-option -t "$P" '"$STOP_OPTION"' 1 \; set-option -t "$P" '"$TRANSCRIPT_OPTION"' "$t" >/dev/null 2>&1
'"$ENSURE_WATCH"'
exit 0'

# A tool about to run is work, unless the tool is itself a question to
# you — a question asked, a plan put up for approval: the hook sees the
# tool's name in what Claude hands it.
TOOL="$HOOK_START"'; '"$READ_INPUT"'
if printf %s "$i" | grep -Eq '"'"'"tool_name": *"(AskUserQuestion|ExitPlanMode)"'"'"'; then s=waiting; '"$SET_STATE"'; exit 0; fi
'"$WORK_BODY"

# An agent stopping is told what still runs, as a Stop hook is; it changes
# nothing else, since Claude takes up what the agent did after.
AGENT_STOP="$HOOK_START"'; '"$READ_INPUT"'
'"$NOTE_BACKGROUND"'
exit 0'

# A permission asked, or a dialog put up: waiting on you.
WAIT="$HOOK_START"'; s=waiting; '"$SET_STATE"'; exit 0'

# Where each conversation's tmux session is written down, on the server:
# one file per Claude session id, holding when the tmux session was made,
# the folder it was started in, and its name. Claude's own records of what
# it runs, which restore-sessions reads first, are taken away when Claude
# ends cleanly — and a shutdown ends it cleanly — so after one, these are
# all that still tie a conversation to its session. Which of them were
# running when the server went down is for the restore to tell, from when
# their transcripts were last written; one is taken away only when it can
# no longer matter, see FORGET_OLD. Before the folder had this name it was
# ~/.ai-sessions/sessions, which the restore still reads and FORGET_OLD
# still clears, until it is empty and goes.
NAMES_DIR_EXPR='$HOME/.ai-sessions/restore-index'
OLD_NAMES_DIR_EXPR='$HOME/.ai-sessions/sessions'

# Writes the conversation in $i down under its session. Done as a
# conversation starts — a new one, resumed, cleared into a new id — and as
# each prompt is sent, so a session renamed is soon written down again.
# The folder is the one tmux started the session in, not Claude's own,
# which may have moved: Claude resumes a conversation only from where it
# began.
NOTE_NAME='id="$(printf %s "$i" | sed -n '"'"'s/.*"session_id": *"\([^"/]*\)".*/\1/p'"'"')"
if [ -n "$id" ]; then n="$(tmux display-message -p -t "$P" "#{session_created}	#{session_path}	#{session_name}" 2>/dev/null)"
  d="'"$NAMES_DIR_EXPR"'"
  [ -n "$n" ] && mkdir -p "$d" 2>/dev/null && printf "%s\n" "$n" >"$d/.$id.$$" 2>/dev/null && mv -f "$d/.$id.$$" "$d/$id" 2>/dev/null
fi'

# A prompt sent: work, and the conversation written down.
PROMPT="$HOOK_START"'; '"$READ_INPUT"'
'"$NOTE_NAME"'
'"$WORK_BODY"

# Takes away the records of conversations that can no longer matter, as
# each conversation starts: its tmux session no longer runs, and neither
# the record nor the conversation's transcript has been written for $1
# days, the config's CONVERSATIONS_KEEP_DAYS. A session still running is
# never forgotten however quiet, and nor is one whose Claude wrote its
# transcript as the server went down, so a restore always finds what it
# needs. The records' old folder goes once it is empty.
forget_old() {
  printf '%s' '{ for d in "'"$NAMES_DIR_EXPR"'" "'"$OLD_NAMES_DIR_EXPR"'"; do
  [ -d "$d" ] || continue
  find "$d" -maxdepth 1 -type f ! -name ".*" -mtime +'"$1"' | while IFS= read -r f; do
    n="$(cut -f3 "$f")"; [ -n "$n" ] && tmux has-session -t "=$n" && continue
    [ -n "$(find "$HOME/.claude/projects" -maxdepth 2 -name "${f##*/}.jsonl" -mtime -'"$1"' | head -n 1)" ] || rm -f "$f"
  done
done; rmdir "'"$OLD_NAMES_DIR_EXPR"'"; } >/dev/null 2>&1'
}

# A conversation starting is written down; one resumed is done until you
# write, since its last turn ended before it was resumed. Records that can
# no longer matter are taken away, see forget_old. With the config's
# SESSION_FILES, the session's files folder follows, see
# session_files_note; the hook ends with exit 0 either way.
STARTED_BODY="$HOOK_START"'; '"$READ_INPUT"'
'"$NOTE_NAME"'
if printf %s "$i" | grep -Eq '"'"'"source": *"resume"'"'"'; then
  tmux set-option -u -t "$P" '"$BACKGROUND_OPTION"' \; set-option -u -t "$P" '"$SHELLS_OPTION"' >/dev/null 2>&1; s=done; '"$SET_STATE"'
fi'

# Claude ending: the word is taken away, the watch with it.
END="$HOOK_START"'; tmux set-option -u -t "$P" '"$STATE_OPTION"' \; set-option -u -t "$P" '"$BACKGROUND_OPTION"' \; set-option -u -t "$P" '"$SHELLS_OPTION"' >/dev/null 2>&1; exit 0'

# A string as JSON has it, newlines and tabs included.
json_string() {
  local s="${1//\\/\\\\}"
  s="${s//\"/\\\"}"
  s="${s//$'\n'/\\n}"
  s="${s//$'\t'/\\t}"
  printf '"%s"' "$s"
}

# One hook entry: an event, the matcher if any, and the command it runs.
hook_entry() {
  local matcher=""
  [ -z "${3:-}" ] || matcher="\"matcher\":$(json_string "$3"),"
  printf '"%s":[{%s"hooks":[{"type":"command","command":%s}]}]' "$1" "$matcher" "$(json_string "$2")"
}

# A string as sh reads it back, in single quotes.
sh_quote() {
  local q="'"
  printf "'%s'" "${1//$q/$q\\$q$q}"
}

# Sets f, on the server, to the config's SESSION_FILES as given in $1: an
# absolute path, or one under the login user's home — ~/..., or relative,
# as every folder the tool asks for is. A hook runs wherever Claude does,
# so a relative path is never left to the folder it happens to be in.
session_files_expr() {
  printf 'f=%s; case "$f" in /*) ;; "~") f="$HOME";; "~/"*) f="$HOME/${f#"~/"}";; *) f="$HOME/$f";; esac; f="${f%%/}"' "$(sh_quote "$1")"
}

# The session's files folder: one per tmux session, under the config's
# SESSION_FILES, made as its Claude starts and named to it in one line,
# which Claude takes in, as it does whatever a SessionStart hook prints.
# Said again on every start, resume, clear and compaction, so the line
# is never lost. Where the folder cannot be made, nothing is said: a
# session is never pointed at a folder that is not there; run-check says
# why. Nothing is ever taken away: when a session's files are done with
# is for the session to say, or for you. The line covers only the
# session's own working files: what belongs to the project it works in
# stays in the project.
SESSION_FILES_SAID_BEFORE="ai-sessions: your own working files, the ones that aren't part of the project you're working in, go in"
SESSION_FILES_SAID_AFTER="when they must survive a reboot, and in your scratchpad or /tmp when they can be lost."
session_files_note() {
  local said
  said="$(sh_quote "$SESSION_FILES_SAID_BEFORE") \"\$d/\" $(sh_quote "$SESSION_FILES_SAID_AFTER")"
  session_files_expr "$1"
  printf '\n%s\n' 'n="$(tmux display-message -p -t "$P" "#{session_name}" 2>/dev/null)"'
  printf '%s\n' 'if [ -n "$n" ]; then d="$f/$(printf %s "$n" | tr / -)"'
  printf '%s\n' "  mkdir -p \"\$d\" 2>/dev/null && [ -w \"\$d\" ] && printf \"%s %s %s\\n\" $said"
  printf '%s' 'fi'
}

# The settings Claude is started with, after the config is loaded. The
# notice Claude gives after a minute of quiet is left out of the
# notifications, so a finished turn stays done.
claude_state_settings() {
  local started="$STARTED_BODY"$'\n'"$(forget_old "$CONVERSATIONS_KEEP_DAYS")"
  [ -z "${SESSION_FILES:-}" ] || started+=$'\n'"$(session_files_note "$SESSION_FILES")"
  started+=$'\n''exit 0'
  printf '{"hooks":{%s,%s,%s,%s,%s,%s,%s,%s}}' \
    "$(hook_entry UserPromptSubmit "$PROMPT")" \
    "$(hook_entry PreToolUse "$TOOL")" \
    "$(hook_entry PostToolUse "$WORK")" \
    "$(hook_entry Notification "$WAIT" 'permission_prompt|elicitation_dialog')" \
    "$(hook_entry Stop "$STOP")" \
    "$(hook_entry SubagentStop "$AGENT_STOP")" \
    "$(hook_entry SessionStart "$started")" \
    "$(hook_entry SessionEnd "$END")"
}
