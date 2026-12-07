# shellcheck shell=bash
# common.sh: helpers shared by the launcher, the run preparer, the seats and
# the result listing. Sourced, never executed. Portable: Linux, macOS (bash
# 3.2, no associative arrays), Git Bash (no GNU timeout).

# Lens order is the report's priority order.
# shellcheck disable=SC2034 # read by every script that sources this file
RC_LENSES="simplicity functionality security maintainability"
# Every seat that has a script under scripts/seats/.
# shellcheck disable=SC2034
RC_SEATS="codex antigravity grok claude-cli kimi-cli cursor-cli opencode-tokenlab opencode-openrouter codex-oss"

# Seats the user turned off on this machine: REVIEW_BOARD_DISABLED_SEATS,
# names separated by commas or whitespace, case-insensitive. A turned-off
# seat is never probed or launched.
# shellcheck disable=SC2034
RC_OFF_REASON="turned off by REVIEW_BOARD_DISABLED_SEATS"
rc_off_list() {
  printf '%s' "${REVIEW_BOARD_DISABLED_SEATS:-}" | tr ',\t\n' '   ' | tr '[:upper:]' '[:lower:]'
}
rc_seat_off() { # $1=seat
  case " $(rc_off_list) " in *" $1 "*) return 0;; esac
  return 1
}

# Lines added or removed in a unified diff, headers excluded. A removed line
# whose text starts with "-- " shows as "--- " and must still count, so file
# headers are recognized by position (between "diff --git" and the first
# "@@"), not by prefix.
rc_changed_lines() { # $1=diff file
  [ -f "$1" ] || { echo 0; return; }
  awk '/^diff --git /{h=1; next} /^@@/{h=0; next} h{next} /^[+-]/{n++} END{print n+0}' "$1"
}

# Wall-clock cap per seat process, from changed lines.
rc_cap_for_lines() { # $1=changed lines
  if [ "$1" -le 6000 ]; then echo 1200
  else echo 1800
  fi
}

# Claude model rule: "<model> <effort>". Fable, low for the local lenses and
# medium for the tribunal's claude-cli seat; Opus xhigh once the weekly Fable
# usage is above 80%. Unknown usage keeps Fable.
rc_model_rule() { # $1=local|tribunal $2=weekly Fable % used (may be empty)
  case "${2:-}" in
    ''|*[!0-9]*) ;;
    *) [ "$2" -gt 80 ] && { echo "opus xhigh"; return; } ;;
  esac
  if [ "$1" = tribunal ]; then echo "fable medium"; else echo "fable low"; fi
}

# OpenAI model rule for the codex seat: "<model> <effort>". Astra at low
# effort; Sol xhigh once the weekly Codex usage is above 60%. Unknown usage
# keeps Astra.
rc_codex_rule() { # $1=weekly Codex % used (may be empty)
  case "${1:-}" in
    ''|*[!0-9]*) ;;
    *) [ "$1" -gt 60 ] && { echo "gpt-6.1-sol xhigh"; return; } ;;
  esac
  echo "gpt-6-astra low"
}

# Reads the Codex usage and applies the rule once:
# "<model>|<effort>|<usage note>|<full>". <full> is empty, or the window that
# is full (5h >= 90% or week >= 95%), and then the codex seat does not run.
rc_codex_pick() {
  pct="" note="week usage unknown" full=""
  if command -v python3 >/dev/null 2>&1 \
     && u=$(python3 "$(dirname "${BASH_SOURCE[0]}")/codex-usage.py" 2>/dev/null); then
    pct=${u%%|*}
    note="week ${pct}% ($(printf '%s' "$u" | cut -d'|' -f2))"
    full=$(printf '%s' "$u" | cut -d'|' -f3)
  fi
  # No word splitting: callers run this inside `IFS='|' read <<EOF`, and
  # bash 3.2 applies that IFS while the here-doc expands.
  r=$(rc_codex_rule "$pct")
  echo "${r% *}|${r#* }|$note|$full"
}

# Text from a CLI or a provider made fit for a seat's one status line and
# status.json: control characters removed, "|" (the status line separator)
# turned into "/", the last non-empty line, at most 300 characters.
rc_reason() {
  printf '%s\n' "$1" | tr -d '\000-\010\013-\037\177' | tr '|' '/' \
    | awk 'NF{l=$0} END{print substr(l, 1, 300)}'
}

# Escape a value for a JSON string body.
rc_json_str() {
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/	/\\t/g' | awk 'BEGIN{ORS=""} NR>1{print "\\n"} {print}'
}

# Read one top-level scalar from a flat JSON object file. jq when present;
# otherwise a sed scan good enough for the files this plugin writes itself.
rc_json_get() { # $1=file $2=key
  if command -v jq >/dev/null 2>&1; then
    jq -r --arg k "$2" '.[$k] // empty | tostring' "$1" 2>/dev/null
  else
    sed -nE 's/.*"'"$2"'":("([^"\\]*(\\.[^"\\]*)*)"|(-?[0-9]+|true|false)).*/\2\4/p' "$1" | head -n 1
  fi
}

rc_bytes() { b=$( { wc -c <"$1"; } 2>/dev/null | tr -cd '0-9'); echo "${b:-0}"; }

# Kill a process and every descendant. A seat runs its CLI inside a function,
# a pipeline or a namespace wrapper, so killing only the direct child would
# leave the CLI running.
rc_kill_tree() { # $1=pid [$2=signal, default TERM]
  for c in $(pgrep -P "$1" 2>/dev/null); do rc_kill_tree "$c" "${2:-TERM}"; done
  kill -s "${2:-TERM}" "$1" 2>/dev/null
}

# Run "$@" with a wall-clock cap. Exit 124 on cap. No GNU timeout needed.
# The watchdog leaves a marker before it kills, so a CLI that traps SIGTERM
# and exits 1 still reads as a timeout. RC_CAP_SIGNAL=KILL for a command that
# may ignore SIGTERM and has nothing to flush.
rc_run_capped() { # $1=seconds, rest=command
  rc_secs=$1; shift
  rc_flag="${TMPDIR:-/tmp}/rc-cap.$$.$RANDOM"
  rm -f "$rc_flag"
  "$@" & rc_cpid=$!
  ( i=0; while [ "$i" -lt "$rc_secs" ]; do sleep 1; kill -0 "$rc_cpid" 2>/dev/null || exit 0; i=$((i + 1)); done
    : >"$rc_flag"; rc_kill_tree "$rc_cpid" "${RC_CAP_SIGNAL:-TERM}" ) & rc_wpid=$!
  wait "$rc_cpid" 2>/dev/null; rc_rc=$?
  rc_kill_tree "$rc_wpid"; wait "$rc_wpid" 2>/dev/null
  if [ -e "$rc_flag" ]; then rm -f "$rc_flag"; return 124; fi
  return "$rc_rc"
}

# Report validation. Exit codes lie: a rejected flag can still exit 0 and
# land on stdout, that is, in the report file. Echoes "ok|<file>" or
# "did-not-report|<reason>".
rc_validate_report() { # $1=report $2=log
  out=$1 log=$2
  head3=$( { head -n 3 "$out"; head -n 3 "$log"; } 2>/dev/null )
  if grep -qiE 'auto-denied|permission request (was )?denied|no output produced' "$out" "$log" 2>/dev/null; then
    echo "did-not-report|tool permission denial (see $(basename "$log"))"
  elif printf '%s\n' "$head3" | grep -qiE 'usage( of|:)|unknown (flag|option|effort level)|unrecognized (option|argument)|invalid model selection|not supported in the selected location|cannot combine'; then
    echo "did-not-report|CLI rejected the invocation (see $(basename "$log"))"
  elif grep -qiE 'usage limit|quota exceeded|out of (credits|quota)|not authenticated|invalid api key' "$log" 2>/dev/null; then
    # Log only: a security review legitimately discusses rate limits and
    # credentials and must not be discarded for saying so.
    echo "did-not-report|quota or auth limit (see $(basename "$log"))"
  elif [ ! -s "$out" ]; then
    echo "did-not-report|empty report (see $(basename "$log"))"
  elif ! awk 'NF{print; exit}' "$out" | tr -d '*#`>_' | grep -qiE '^[[:space:]]*verdict[[:space:]]*:'; then
    echo "did-not-report|no verdict on line 1 (see $(basename "$out"))"
  else
    echo "ok|$out"
  fi
}

# Default root for run directories.
rc_runs_root() {
  r=${CLAUDE_SCRATCHPAD:-${TMPDIR:-/tmp}}
  echo "${r%/}/review-board"
}

# Index of every run directory ever prepared, newest last. Lets
# /review-board:review-result find runs made from other sessions or --run-dir.
rc_index_file() {
  echo "${XDG_STATE_HOME:-$HOME/.local/state}/review-board/runs.txt"
}
