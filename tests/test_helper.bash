# Shared setup for the bats suite. Every test runs with a PATH that holds
# only the fake CLIs it installs plus the system tools the scripts need, so
# a reviewer CLI installed on the developer's machine never leaks in.

ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
SCRIPTS="$ROOT/scripts"
HOST_BASH="$(command -v bash)"

SYSTEM_TOOLS="bash sh env cat cut tr sed awk grep head tail wc date mkdir rm rmdir mv cp ls
  basename dirname sleep kill pgrep perl jq git find xargs sort touch chmod mktemp uname
  setsid nohup readlink diff od printf true false tee ln python3"

setup_env() {
  FAKEBIN="$BATS_TEST_TMPDIR/fakebin"
  SYSBIN="$BATS_TEST_TMPDIR/sysbin"
  mkdir -p "$FAKEBIN" "$SYSBIN"
  for t in $SYSTEM_TOOLS; do
    p=$(command -v "$t" 2>/dev/null) || continue
    case "$p" in /*) ln -sf "$p" "$SYSBIN/$t" ;; esac
  done
  export PATH="$FAKEBIN:$SYSBIN"
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_STATE_HOME="$BATS_TEST_TMPDIR/state"
  export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
  # The scratchpad is reached through a symlink, as macOS reaches $TMPDIR
  # (/var -> /private/var), so path handling is tested on every host.
  export TMPDIR="$BATS_TEST_TMPDIR"
  mkdir -p "$BATS_TEST_TMPDIR/scratch.real"
  ln -sfn "$BATS_TEST_TMPDIR/scratch.real" "$BATS_TEST_TMPDIR/scratch"
  export CLAUDE_SCRATCHPAD="$BATS_TEST_TMPDIR/scratch"
  export SCRATCH_REAL; SCRATCH_REAL=$(cd "$CLAUDE_SCRATCHPAD" && pwd -P)
  export FAKE_LOG="$BATS_TEST_TMPDIR/fake.log"
  mkdir -p "$HOME" "$CLAUDE_SCRATCHPAD"
  unset OLLAMA_REVIEWER_MODEL OLLAMA_REVIEWER_MAX_SECONDS OLLAMA_REVIEWER_MAX_TOKENS CURSOR_CLI_MODEL KIMI_CLI_MODEL RC_CAP_SECONDS
  unset RC_CLAUDE_MODEL RC_CLAUDE_EFFORT RC_CODEX_MODEL RC_CODEX_EFFORT RC_CODEX_USAGE
  unset FAKE_MODE FAKE_OPENCODE FAKE_CODEX_WEEK FAKE_NUM_CTX FAKE_SHOW_FAIL
  unset OLLAMA_SELECTOR OLLAMA_HOST CODEX_OSS_BASE_URL REVIEW_BOARD_DISABLED_SEATS
  unset OPENCODE_TOKENLAB_MODEL OPENCODE_OPENROUTER_MODEL FAKE_OPENCODE FAKE_OPENCODE_MODELS
  unset OPENCODE_CONFIG_CONTENT OPENCODE_CONFIG_PROJECT_DISABLE OPENCODE_DISABLE_CLAUDE_CODE
}

# A fake opencode for the OpenCode provider seats.
# `opencode models`: prints $FAKE_OPENCODE_MODELS (default: one Token Lab and
#   two OpenRouter models, CRLF line ends as a native Windows build prints
#   them), or sleeps when FAKE_OPENCODE=hang. Logs its env to
#   $FAKE_LOG.opencode_models_env.
# `opencode run`: logs argv to $FAKE_LOG.opencode, OPENCODE_CONFIG_CONTENT to
#   $FAKE_LOG.opencode_config, the two disable variables to
#   $FAKE_LOG.opencode_env. FAKE_OPENCODE picks the stream:
#   ok (default) | busy (503) | limited (429) | bad (400) | nostatus |
#   dirty (a multi-line message with "|") | silent (exit 1, no error event) |
#   errorzero (error event, exit 0), each as opencode prints it after it gives
#   up retrying.
fake_opencode() {
  cat >"$FAKEBIN/opencode" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = models ]; then
  echo "project=${OPENCODE_CONFIG_PROJECT_DISABLE:-} claude=${OPENCODE_DISABLE_CLAUDE_CODE:-}" >>"$FAKE_LOG.opencode_models_env"
  [ "${FAKE_OPENCODE:-}" = hang ] && { sleep 30; exit 0; }
  printf '%s\r\n' ${FAKE_OPENCODE_MODELS:-amd-tokenlab/DeepSeek-V4-Flash openrouter/openrouter/free openrouter/v/m:free}
  exit 0
fi
echo "$*" >>"$FAKE_LOG.opencode"
printf '%s\n' "${OPENCODE_CONFIG_CONTENT:-}" >>"$FAKE_LOG.opencode_config"
echo "project=${OPENCODE_CONFIG_PROJECT_DISABLE:-} claude=${OPENCODE_DISABLE_CLAUDE_CODE:-}" >>"$FAKE_LOG.opencode_env"
err() { printf '{"type":"error","error":%s}\n' "$1"; }
case "${FAKE_OPENCODE:-ok}" in
  limited) err '{"type":"provider.rate-limit","message":"Rate limit exceeded.","status":429}'; exit 1 ;;
  bad) err '{"type":"provider.invalid-request","message":"Unknown model.","status":400}'; exit 1 ;;
  nostatus) err '{"type":"provider.unknown","message":"connection refused"}'; exit 1 ;;
  dirty) err '{"type":"provider.internal","message":"upstream | failed\nsecond line","status":502}'; exit 1 ;;
  silent) exit 1 ;;
  errorzero) err '{"type":"provider.internal","message":"Overloaded.","status":503}'; exit 0 ;;
  ok) printf '%s\n' \
    '{"type":"step_start","part":{"messageID":"m1","type":"step-start"}}' \
    '{"type":"text","part":{"messageID":"m1","type":"text","text":"I will read the diff."}}' \
    '{"type":"tool_use","part":{"messageID":"m1","type":"tool","tool":"read"}}' \
    '{"type":"text","part":{"messageID":"m2","type":"text","text":"I have what I need.\n\nVerdict: pass\n"}}' \
    '{"type":"text","part":{"messageID":"m2","type":"text","text":"Not checked: nothing."}}' \
    '{"type":"step_finish","part":{"messageID":"m2","type":"step-finish","reason":"stop"}}' ;;
  busy) printf '%s\n' \
    '{"type":"retry","attempt":1,"error":{"type":"provider.internal","message":"The model is at capacity. Please try again later.","status":503}}' \
    '{"type":"error","error":{"type":"provider.internal","message":"The model is at capacity. Please try again later.","status":503}}'
    exit 1 ;;
esac
EOF
  chmod +x "$FAKEBIN/opencode"
}

setup() { setup_env; }

# A fake CLI that does nothing useful; enough for a PATH gate.
fake_plain() { # $1=name
  printf '#!/usr/bin/env bash\nexit 0\n' >"$FAKEBIN/$1"
  chmod +x "$FAKEBIN/$1"
}

# A fake codex: writes a report to the -o file. FAKE_MODE picks the report:
#   ok (default) | noverdict (and an error line on stderr) | sleep (streams
#   to stderr, never finishes) | compact (prints codex's compaction line,
#   never finishes)
# Each call logs "start <oss|cloud>" and "end <oss|cloud>" to $FAKE_LOG and
# its -m model to $FAKE_LOG.models, its -c values to $FAKE_LOG.config,
# its CODEX_OSS_BASE_URL (when set) to $FAKE_LOG.base.
# `codex app-server` answers the rate-limit
# read with a weekly usage of $FAKE_CODEX_WEEK % and a 5h usage of
# ${FAKE_CODEX_5H:-10} %, or an error when FAKE_CODEX_WEEK is unset.
fake_codex() {
  cat >"$FAKEBIN/codex" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = app-server ]; then
  while IFS= read -r l; do
    case "$l" in *'"id": 2'*)
      if [ -n "${FAKE_CODEX_WEEK:-}" ]; then
        printf '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":%s,"windowDurationMins":300,"resetsAt":null},"secondary":{"usedPercent":%s,"windowDurationMins":10080,"resetsAt":null}}}}\n' "${FAKE_CODEX_5H:-10}" "$FAKE_CODEX_WEEK"
      else
        printf '{"id":2,"error":{"message":"not signed in"}}\n'
      fi ;;
    esac
  done
  exit 0
fi
out="" kind=cloud
while [ $# -gt 0 ]; do
  case "$1" in
    -o) out=$2; shift 2 ;;
    -m) echo "$2" >>"$FAKE_LOG.models"; shift 2 ;;
    -c) echo "$2" >>"$FAKE_LOG.config"; shift 2 ;;
    --oss) kind=oss; shift ;;
    *) shift ;;
  esac
done
[ -n "${CODEX_OSS_BASE_URL:-}" ] && echo "$CODEX_OSS_BASE_URL" >>"$FAKE_LOG.base"
echo "start $kind" >>"$FAKE_LOG"
case "${FAKE_MODE:-ok}" in
  ok) sleep "${FAKE_SLEEP:-0}"
      printf 'Verdict: pass\n1. a.sh:L1 | 🔵 nit | name lies. Rename.\nNot checked: nothing.\n' >"$out" ;;
  noverdict) printf 'Hello, here is my review.\n' >"$out"; printf 'Error: connection reset by peer\n\n' >&2 ;;
  sleep) echo "working" >&2; sleep 30 ;;
  compact) echo "context compacted" >&2; sleep 30 ;;
esac
echo "end $kind" >>"$FAKE_LOG"
EOF
  chmod +x "$FAKEBIN/codex"
}

# A fake ollama whose `show` reports a trained context of 131072 and, when
# FAKE_NUM_CTX is set, that num_ctx parameter; FAKE_SHOW_FAIL=1 makes `show`
# fail. Each call logs its OLLAMA_HOST (when set) to $FAKE_LOG.ollama_host.
fake_ollama_show() {
  cat >"$FAKEBIN/ollama" <<'EOS'
#!/usr/bin/env bash
[ -n "${OLLAMA_HOST:-}" ] && echo "$OLLAMA_HOST" >>"$FAKE_LOG.ollama_host"
[ "${1:-}" = show ] || exit 0
[ -n "${FAKE_SHOW_FAIL:-}" ] && exit 1
printf '  Model\n    context length      131072\n\n'
[ -n "${FAKE_NUM_CTX:-}" ] && printf '  Parameters\n    num_ctx        %s\n' "$FAKE_NUM_CTX"
exit 0
EOS
  chmod +x "$FAKEBIN/ollama"
}

# An OLLAMA_SELECTOR script with the given body. Each call logs its argv to
# $FAKE_LOG.selector.
fake_selector() { # $1=body
  printf '#!/usr/bin/env bash\necho "$*" >>"%s"\n%s\n' "$FAKE_LOG.selector" "$1" >"$BATS_TEST_TMPDIR/select"
  chmod +x "$BATS_TEST_TMPDIR/select"
  export OLLAMA_SELECTOR="$BATS_TEST_TMPDIR/select"
}

# A fake claude whose auth check passes.
fake_claude() {
  cat >"$FAKEBIN/claude" <<'EOF'
#!/usr/bin/env bash
[ "$1" = auth ] && exit 0
cat >/dev/null
printf 'Verdict: pass with concerns\nNot checked: nothing.\n'
EOF
  chmod +x "$FAKEBIN/claude"
}

# A git repository whose default branch main has one commit, as origin/main
# and origin/HEAD, with the branch feature checked out on top of it.
make_repo() { # $1=dir
  git init -q "$1"
  git -C "$1" config user.email t@example.com
  git -C "$1" config user.name t
  git -C "$1" checkout -q -b main
  printf 'one\ntwo\n' >"$1/a.txt"
  git -C "$1" add a.txt
  git -C "$1" commit -q -m "first"
  git -C "$1" update-ref refs/remotes/origin/main HEAD
  git -C "$1" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
  git -C "$1" checkout -q -b feature
}

# One commit on feature that changes a.txt.
commit_change() { # $1=dir
  printf 'one\nTWO\nthree\n' >"$1/a.txt"
  git -C "$1" commit -q -am "change"
}

# A prepared run directory over the current branch; echoes its path.
prepared_run() {
  repo="$BATS_TEST_TMPDIR/repo"
  make_repo "$repo"
  commit_change "$repo"
  "$HOST_BASH" "$SCRIPTS/prepare-run.sh" -C "$repo" -M tribunal prepare >"$BATS_TEST_TMPDIR/run.json"
  sed -nE 's/.*"run_dir":"([^"]*)".*/\1/p' "$BATS_TEST_TMPDIR/run.json"
}
