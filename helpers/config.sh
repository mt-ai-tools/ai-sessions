#!/usr/bin/env bash
# Where the config lives and what it must hold — in one place, so every
# script reads the same file and fails the same way. Sourced, never executed.

CONFIG_FILE="$(dirname "${BASH_SOURCE[0]}")/../config"
CONFIG_SAMPLE="$(dirname "${BASH_SOURCE[0]}")/../config.sample"

# How often the watch script asks the server again, in seconds, unless the
# config says otherwise. Half a minute is slow enough to cost nothing and
# fast enough that a session started elsewhere is not long in appearing.
DEFAULT_REFRESH_SECONDS=30

# How often listen-ports reads its probe again, unless the config says
# otherwise. Short, since a session that asked for a port is waiting on it.
DEFAULT_PORTS_REFRESH_SECONDS=5

# How many days the restore index on the server keeps a record whose tmux
# session has ended, unless the config says otherwise.
DEFAULT_RESTORE_INDEX_KEEP_DAYS=30

# Loads the config into the caller's shell. Missing or incomplete, it says
# where the sample is and fails: a tool that guessed a server would connect
# somewhere you did not choose. Keys the config leaves out are empty, so a
# config written before they existed still loads.
load_config() {
  if [ ! -f "$CONFIG_FILE" ]; then
    echo "ai-sessions: no config at $CONFIG_FILE — copy $CONFIG_SAMPLE there and fill it in" >&2
    return 1
  fi
  # shellcheck disable=SC1090
  . "$CONFIG_FILE"
  if [ -z "${SERVER:-}" ]; then
    echo "ai-sessions: $CONFIG_FILE names no SERVER — see $CONFIG_SAMPLE" >&2
    return 1
  fi
  REFRESH_SECONDS="${REFRESH_SECONDS:-$DEFAULT_REFRESH_SECONDS}"
  TMUX_SESSIONS="${TMUX_SESSIONS:-}"
  TAILSCALE_NODE="${TAILSCALE_NODE:-}"
  NUMBER_SESSIONS="${NUMBER_SESSIONS:-}"
  AUTO_RESTORE="${AUTO_RESTORE:-false}"
  SESSION_FILES="${SESSION_FILES:-}"
  RESTORE_INDEX_KEEP_DAYS="${RESTORE_INDEX_KEEP_DAYS:-$DEFAULT_RESTORE_INDEX_KEEP_DAYS}"
  case "$RESTORE_INDEX_KEEP_DAYS" in ''|*[!0-9]*|0)
    echo "ai-sessions: RESTORE_INDEX_KEEP_DAYS in $CONFIG_FILE must be a whole number of days, 1 or more — see $CONFIG_SAMPLE" >&2
    return 1 ;;
  esac
  PORTS_REFRESH_SECONDS="${PORTS_REFRESH_SECONDS:-$DEFAULT_PORTS_REFRESH_SECONDS}"
}
