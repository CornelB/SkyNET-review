#!/usr/bin/env bash
# tokenlab seat: AMD Token Lab through OpenCode, headless, read tools only.
# Contract: lib/seat.sh.
#
# OpenCode has Token Lab built in as provider `amd-tokenlab` and reads the key
# from AMD_TOKENLAB_API_KEY. --standalone runs a private server per lens, so
# the key and the worktree cwd come from this process, not from OpenCode's
# background service.
#
# OpenCode has no sandbox; permissions do the job. The job config denies every
# tool, then allows read (not .env files), grep, glob and list. Outside the
# worktree it opens only the files at the top of the run directory, where the
# scope block's diff.patch and pr-body.md are; reports/, with the other
# seats' reports, stays closed.
# The last matching rule wins and these rules come after OpenCode's defaults.
# No --auto: nothing is left at "ask".
#
# Token Lab is a shared beta: a busy model answers HTTP 5xx ("at capacity"),
# and four lenses at once can hit the 30 requests a minute limit. OpenCode
# retries both itself; a 5xx for about 90 s, then it exits 1 with an error
# event in its JSON stream, and the seat reports that message as the lens
# failing.
set -u
SEAT=tokenlab
TOKENLAB_DEFAULT_MODEL=amd-tokenlab/DeepSeek-V4-Flash

# The job config. The prompt file is <run-dir>/prompts/<lens>.md.
tokenlab_config() {
  # external_directory matches "<parent dir>/*" of a path: <run-dir>/* opens
  # the run directory's own files, <run-dir>/*/* closes its subfolders.
  run_dir=$(cd "$(dirname "$PROMPT_FILE")/.." && pwd)
  jq -nc --arg top "$run_dir/*" --arg sub "$run_dir/*/*" '{permission: {
    "*": "deny",
    read: {"*": "allow", "*.env": "deny", "*.env.*": "deny"},
    grep: "allow", glob: "allow", list: "allow",
    external_directory: {"*": "deny", ($top): "allow", ($sub): "deny"}}}'
}

seat_gate() {
  command -v opencode >/dev/null 2>&1 || { GATE_REASON="opencode not on PATH"; return 1; }
  command -v jq >/dev/null 2>&1 || { GATE_REASON="jq not on PATH (needed to read opencode's stream)"; return 1; }
  [ -n "${AMD_TOKENLAB_API_KEY:-}" ] || { GATE_REASON="AMD_TOKENLAB_API_KEY not set"; return 1; }
  return 0
}

seat_describe() { echo "${TOKENLAB_MODEL:-$TOKENLAB_DEFAULT_MODEL}, opencode read tools only"; }

seat_stream() { echo "${OUT%.md}.stream.jsonl"; }

# The last error event of the stream: "HTTP <status>: <message>".
tokenlab_error() {
  jq -rnR '[ inputs | fromjson? | select(type == "object" and .type == "error") | .error ]
    | last // empty | "HTTP \(.status // "?"): \(.message // "unknown error")"' "$(seat_stream)" 2>/dev/null \
    | head -c 200
}

seat_failure() {
  err=$(tokenlab_error)
  [ -n "$err" ] || return 0
  case "$err" in
    "HTTP 5"*) echo "Token Lab busy or down, $err" ;;
    *) echo "$err" ;;
  esac
}

seat_invoke() {
  # The report is the text of the last assistant message: the text parts of
  # earlier steps are progress lines between tool calls. Lines the model puts
  # before its verdict line in that message are progress too and are dropped;
  # with no verdict line the text stays whole and the launcher rejects it.
  raw=$(seat_stream)
  config=$(tokenlab_config) || return 1
  # The reviewed tree is untrusted: without OPENCODE_CONFIG_PROJECT_DISABLE
  # its own opencode.json and .opencode/ load, and their agent rules outrank
  # the job config (verified 2026-12-07: a repo opencode.json re-allowed edit).
  # OPENCODE_DISABLE_CLAUDE_CODE keeps ~/.claude instructions and skills out
  # of the prompt that leaves the machine.
  OPENCODE_CONFIG_PROJECT_DISABLE=1 OPENCODE_DISABLE_CLAUDE_CODE=1 OPENCODE_CONFIG_CONTENT=$config opencode run --standalone --archived --agent build \
    -m "${TOKENLAB_MODEL:-$TOKENLAB_DEFAULT_MODEL}" --format json -- "$PROMPT" >"$raw" 2>"$LOG" || return $?
  jq -rnR '[ inputs | fromjson? | select(type == "object" and .type == "text") | .part ]
    | (last.messageID // "") as $m | map(select(.messageID == $m) | .text // empty) | join("")' \
    "$raw" 2>>"$LOG" | awk '{ l[NR] = $0 } !v && /^[[:space:]*#`>_]*[Vv]erdict[[:space:]]*:/ { v = NR }
      END { for (i = (v ? v : 1); i <= NR; i++) print l[i] }' >"$OUT"
  # An error event with no answer is a failure even when opencode exits 0.
  if [ ! -s "$OUT" ] && [ -n "$(tokenlab_error)" ]; then return 1; fi
  return 0
}

# shellcheck source=../lib/seat.sh
. "$(cd "$(dirname "$0")" && pwd)/../lib/seat.sh"
seat_main "$@"
