# shellcheck shell=bash
# opencode-common.sh: the seat functions shared by the OpenCode provider seats
# (opencode-tokenlab.sh, opencode-openrouter.sh). Sourced, never executed.
# Contract: lib/seat.sh. The sourcing seat sets:
#   SEAT          seat name
#   OC_PREFIX     OpenCode provider prefix (amd-tokenlab, openrouter)
#   OC_MODEL_VAR  name of the variable holding the model id without the prefix
#   OC_NAME       provider name for failure reasons
#
# The seat always runs <prefix>/<id>: OpenRouter's own ids (openrouter/free)
# run as openrouter/openrouter/free, as OpenCode lists them. No default model:
# a key alone turns nothing on.
#
# OpenCode runs with a private server per lens (--standalone), so the
# provider key and the worktree cwd come from this process. It has no
# sandbox; the job config does the job: every tool denied, then read (not
# .env files), grep, glob and list allowed. Outside the worktree only the
# files at the top of the run directory open, where the scope block's
# diff.patch and pr-body.md are; reports/, with the other seats' reports,
# stays closed. No --auto: nothing is left at "ask".
#
# The reviewed tree is untrusted: OPENCODE_CONFIG_PROJECT_DISABLE keeps its
# opencode.json and .opencode/ from loading (their agent rules outrank the
# job config; a repo opencode.json re-allowed edit, verified 2026-12-07).
# OPENCODE_DISABLE_CLAUDE_CODE keeps ~/.claude instructions and skills out of
# the prompt that leaves the machine.
#
# A busy provider answers HTTP 5xx, a spent free tier or a full minute HTTP
# 429. OpenCode retries both itself for about 80 to 90 s, then exits 1 with
# an error event in its JSON stream; the seat reports that error as the lens
# failing.

oc_id() { eval "printf '%s' \"\${$OC_MODEL_VAR:-}\""; }
oc_model() { echo "$OC_PREFIX/$(oc_id)"; }

# Every opencode call of the seat.
oc_exec() { OPENCODE_CONFIG_PROJECT_DISABLE=1 OPENCODE_DISABLE_CLAUDE_CODE=1 opencode "$@"; }

# OpenCode lists a provider's models only when the provider's key reaches it.
# Output goes to files, so a child left behind by the private server cannot
# hold the gate open.
oc_model_listed() {
  ls_out=$(mktemp) ls_err=$(mktemp)
  RC_CAP_SIGNAL=KILL rc_run_capped 10 oc_exec models --standalone </dev/null >"$ls_out" 2>"$ls_err"
  ls_rc=$?
  tr -d '\r' <"$ls_out" | grep -qxF "$(oc_model)"
  found=$?
  rm -f "$ls_out" "$ls_err"
  if [ "$ls_rc" -eq 124 ]; then GATE_REASON="opencode models timed out"; return 1; fi
  [ "$found" -eq 0 ] && return 0
  GATE_REASON="$(oc_model) not listed by opencode (provider key missing or wrong model id)"
  return 1
}

seat_gate() {
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) GATE_REASON="not supported on Windows shells (paths)"; return 1 ;;
  esac
  command -v opencode >/dev/null 2>&1 || { GATE_REASON="opencode not on PATH"; return 1; }
  command -v jq >/dev/null 2>&1 || { GATE_REASON="jq not on PATH (needed to read opencode's stream)"; return 1; }
  [ -n "$(oc_id)" ] || { GATE_REASON="$OC_MODEL_VAR not set"; return 1; }
  # The model list belongs to discovery: the worker discovers seconds before
  # the lenses start.
  [ "$CHECK" -eq 1 ] || return 0
  oc_model_listed
}

seat_describe() { echo "$(oc_model), opencode read tools only"; }

seat_stream() { echo "${OUT%.md}.stream.jsonl"; }

# The job config. The prompt file is <run-dir>/prompts/<lens>.md.
# external_directory matches "<parent dir>/*" of a path: <run-dir>/* opens
# the run directory's own files, <run-dir>/*/* closes its subfolders.
oc_config() {
  run_dir=$(cd "$(dirname "$PROMPT_FILE")/.." && pwd)
  jq -nc --arg top "$run_dir/*" --arg sub "$run_dir/*/*" '{permission: {
    "*": "deny",
    read: {"*": "allow", "*.env": "deny", "*.env.*": "deny"},
    grep: "allow", glob: "allow", list: "allow",
    external_directory: {"*": "deny", ($top): "allow", ($sub): "deny"}}}'
}

# The last error event of the stream, as a reason; empty when there is none.
oc_error() {
  err=$(jq -rnR --arg name "$OC_NAME" '[ inputs | fromjson? | select(type == "object" and .type == "error") | .error ]
    | last // empty
    | ((.message // .type // "unknown error") | tostring | gsub("[\\r\\n]+"; " ")) as $m
    | if .status == null then $m
      elif .status >= 500 then "\($name) busy or down, HTTP \(.status): \($m)"
      elif .status == 429 then "\($name) rate limit, HTTP 429: \($m)"
      else "HTTP \(.status): \($m)" end' "$(seat_stream)" 2>/dev/null)
  [ -n "$err" ] && rc_reason "$err"
}

seat_failure() { oc_error; }

seat_invoke() {
  # The report is the text of the last assistant message: the text parts of
  # earlier steps are progress lines between tool calls. Lines the model puts
  # before its verdict line in that message are progress too and are dropped;
  # with no verdict line the text stays whole and the launcher rejects it.
  raw=$(seat_stream)
  config=$(oc_config) || return 1
  OPENCODE_CONFIG_CONTENT=$config oc_exec run --standalone --archived --agent build \
    -m "$(oc_model)" --format json -- "$PROMPT" >"$raw" 2>"$LOG" || return $?
  jq -rnR '[ inputs | fromjson? | select(type == "object" and .type == "text") | .part ]
    | (last.messageID // "") as $m | map(select(.messageID == $m) | .text // empty) | join("")' \
    "$raw" 2>>"$LOG" | awk '{ l[NR] = $0 } !v && /^[[:space:]*#`>_]*[Vv]erdict[[:space:]]*:/ { v = NR }
      END { for (i = (v ? v : 1); i <= NR; i++) print l[i] }' >"$OUT"
  # An error event with no answer is a failure even when opencode exits 0.
  if ! grep -q '[^[:space:]]' "$OUT" && [ -n "$(oc_error)" ]; then return 1; fi
  return 0
}

# shellcheck source=../lib/seat.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../lib/seat.sh"
