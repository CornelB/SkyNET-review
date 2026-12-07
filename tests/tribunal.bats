#!/usr/bin/env bats
# The tribunal launcher end to end with fake CLIs, and its status output.

load test_helper

tribunal() { "$HOST_BASH" "$SCRIPTS/run-tribunal.sh" "$@"; }
runs() { "$HOST_BASH" "$SCRIPTS/runs.sh" "$@"; }

@test "zero seats: start aborts loudly and launches nothing" {
  d=$(prepared_run)
  run tribunal start "$d"
  [ "$status" -eq 3 ]
  [[ "$output" == *"zero seats available"* ]]
  [[ "$output" == *"codex|disabled|codex not on PATH"* ]]
  [ ! -f "$d/tribunal.pid" ]
  [ -z "$(ls "$d/reports")" ]
}

@test "one seat: four lens cells, validated, status.json done" {
  fake_codex
  d=$(prepared_run)
  run tribunal run "$d"
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 4 ]
  for lens in simplicity functionality security maintainability; do
    grep -qx "$lens|codex|ok|gpt-6-astra, low, week usage unknown, read-only sandbox" "$d/reports/$lens.codex.status"
    head -n 1 "$d/reports/$lens.codex.md" | grep -qx 'Verdict: pass'
  done
  grep -q '"state":"done"' "$d/status.json"
  grep -q '"cells_total":4,"cells_done":4' "$d/status.json"
  grep -q '"seats":\["codex"\]' "$d/status.json"
  grep -q '"grok":"grok not on PATH"' "$d/status.json"
  grep -q '"dead":\[\]' "$d/status.json"
  grep -q '"claude_model":"fable","claude_effort":"medium","codex_model":"gpt-6-astra","codex_effort":"low"' "$d/status.json"
}

@test "codex: Astra low up to 60% weekly usage, Sol xhigh above" {
  fake_codex
  d=$(prepared_run)
  FAKE_CODEX_WEEK=60 run tribunal run -s codex "$d"
  [ "$status" -eq 0 ]
  grep -q '|ok|gpt-6-astra, low, week 60% (live), read-only sandbox' "$d/reports/security.codex.status"
  [ "$(sort -u "$FAKE_LOG.models")" = gpt-6-astra ]
  : >"$FAKE_LOG.models"
  FAKE_CODEX_WEEK=61 run tribunal run -s codex "$d"
  grep -q '|ok|gpt-6.1-sol, xhigh, week 61% (live), read-only sandbox' "$d/reports/security.codex.status"
  grep -q '"codex_model":"gpt-6.1-sol","codex_effort":"xhigh","codex_usage":"week 61% (live)"' "$d/status.json"
  [ "$(sort -u "$FAKE_LOG.models")" = gpt-6.1-sol ]
}

@test "codex: full usage lists the seat as skipped and runs no codex cell" {
  fake_codex; fake_plain grok
  d=$(prepared_run)
  FAKE_CODEX_5H=100 FAKE_CODEX_WEEK=12 run tribunal run -s codex,grok "$d"
  [ "$status" -eq 0 ]
  grep -q '"seats":\["grok"\]' "$d/status.json"
  grep -q '"skipped":{"codex":"codex usage full: 5h 100%, resets unknown"}' "$d/status.json"
  [ -z "$(ls "$d"/reports/*.codex.* 2>/dev/null)" ]
}

@test "codex: the last session snapshot stands in when the live read fails" {
  fake_codex
  d=$(prepared_run)
  mkdir -p "$HOME/.codex/sessions/2026/10/16"
  printf '{"timestamp":"2026-10-16T10:00:00Z","payload":{"rate_limits":{"primary":{"used_percent":10,"window_minutes":300,"resets_at":null},"secondary":{"used_percent":75.5,"window_minutes":10080,"resets_at":null}}}}\n' \
    >"$HOME/.codex/sessions/2026/10/16/rollout-1.jsonl"
  run tribunal run -s codex "$d"
  grep -q '|ok|gpt-6.1-sol, xhigh, week 76% (snapshot)' "$d/reports/security.codex.status"
}

@test "codex: an installed ai-usage skill wins over the codex read" {
  fake_codex
  d=$(prepared_run)
  mkdir -p "$HOME/.agents/skills/ai-usage/scripts"
  printf '%s\n' 'print("[{\"provider\": \"codex\", \"source\": \"oauth\", \"windows\": [{\"name\": \"week\", \"used_percent\": 70.2, \"window_minutes\": 10080, \"resets_at\": \"2099-01-01T00:00:00Z\"}]}]")' \
    >"$HOME/.agents/skills/ai-usage/scripts/ai_usage.py"
  FAKE_CODEX_WEEK=10 run tribunal run -s codex "$d"
  grep -q '|ok|gpt-6.1-sol, xhigh, week 71% (ai-usage)' "$d/reports/security.codex.status"
}

@test "codex: the skynet plugin's usage skill wins over an old ai-usage skill" {
  fake_codex
  d=$(prepared_run)
  root="$HOME/.claude/plugins/cache/local/skynet/0.1.0"
  mkdir -p "$root/skills/usage/scripts" "$HOME/.agents/skills/ai-usage/scripts"
  printf '{"version": 2, "plugins": {"skynet@local": [{"installPath": "%s"}]}}\n' "$root" >"$HOME/.claude/plugins/installed_plugins.json"
  printf '%s\n' 'print("[{\"provider\": \"codex\", \"source\": \"oauth\", \"windows\": [{\"name\": \"week\", \"used_percent\": 80.1, \"window_minutes\": 10080, \"resets_at\": \"2099-01-01T00:00:00Z\"}]}]")' \
    >"$root/skills/usage/scripts/ai_usage.py"
  printf '%s\n' 'print("[]")' >"$HOME/.agents/skills/ai-usage/scripts/ai_usage.py"
  FAKE_CODEX_WEEK=10 run tribunal run -s codex "$d"
  grep -q '|ok|gpt-6.1-sol, xhigh, week 81% (ai-usage)' "$d/reports/security.codex.status"
}

@test "codex: the usage skill is found under the GitHub marketplace plugin name" {
  fake_codex
  d=$(prepared_run)
  root="$HOME/.claude/plugins/cache/SkyNET-marketplace/SkyNET-agents/0.7.0"
  mkdir -p "$root/skills/usage/scripts"
  printf '{"version": 2, "plugins": {"SkyNET-agents@SkyNET-marketplace": [{"installPath": "%s"}]}}\n' "$root" >"$HOME/.claude/plugins/installed_plugins.json"
  printf '%s\n' 'print("[{\"provider\": \"codex\", \"source\": \"oauth\", \"windows\": [{\"name\": \"week\", \"used_percent\": 80.1, \"window_minutes\": 10080, \"resets_at\": \"2099-01-01T00:00:00Z\"}]}]")' \
    >"$root/skills/usage/scripts/ai_usage.py"
  FAKE_CODEX_WEEK=10 run tribunal run -s codex "$d"
  grep -q '|ok|gpt-6.1-sol, xhigh, week 81% (ai-usage)' "$d/reports/security.codex.status"
}

@test "-m and -e reach the claude-cli seat" {
  fake_claude
  d=$(prepared_run)
  run tribunal run -s claude-cli -m fable -e medium "$d"
  [ "$status" -eq 0 ]
  grep -q '"claude_model":"fable","claude_effort":"medium"' "$d/status.json"
  grep -q '|ok|fable, medium, plan mode' "$d/reports/security.claude-cli.status"
}

@test "claude-cli: a 400 on the chosen model reruns the lens on opus xhigh" {
  cat >"$FAKEBIN/claude" <<'EOF'
#!/usr/bin/env bash
[ "$1" = auth ] && exit 0
cat >/dev/null
case " $* " in
  *" --model fable "*) echo 'API Error: 400 {"message":"must have data retention enabled"}'; exit 1 ;;
esac
printf 'Verdict: pass\nNot checked: nothing.\n'
EOF
  chmod +x "$FAKEBIN/claude"
  d=$(prepared_run)
  run tribunal run -s claude-cli "$d"
  [ "$status" -eq 0 ]
  grep -q '|ok|opus, xhigh (fable rejected: API Error 400), plan mode' "$d/reports/security.claude-cli.status"
  head -n 1 "$d/reports/security.claude-cli.md" | grep -qx 'Verdict: pass'
  grep -q 'retrying on opus xhigh' "$d/reports/security.claude-cli.log"
}

@test "grok: a spent usage quota skips the seat at pre-flight" {
  cat >"$FAKEBIN/grok" <<'EOF'
#!/usr/bin/env bash
echo "start" >>"$FAKE_LOG"
echo "Error: You've reached your free Grok Build usage limit for now." >&2
exit 1
EOF
  chmod +x "$FAKEBIN/grok"
  d=$(prepared_run)
  run tribunal run -s grok "$d"
  [ "$status" -eq 0 ]
  grep -q '^security|grok|skipped|usage limit reached' "$d/reports/security.grok.status"
  [ "$(grep -c start "$FAKE_LOG")" -eq 1 ]
}

@test "grok: the report is the final message, not the progress lines before it" {
  cat >"$FAKEBIN/grok" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' \
  '{"type":"system","subtype":"init"}' \
  '{"type":"assistant","message":{"content":[{"type":"text","text":"I will read the diff."},{"type":"tool_use","name":"read_file"}]}}' \
  '{"type":"assistant","message":{"content":[{"type":"text","text":"Verdict: pass\nNot checked: nothing."}]}}' \
  '{"type":"result","subtype":"success","result":"Verdict: pass\nNot checked: nothing."}'
EOF
  chmod +x "$FAKEBIN/grok"
  d=$(prepared_run)
  run tribunal run -s grok "$d"
  [ "$status" -eq 0 ]
  grep -q '^security|grok|ok|' "$d/reports/security.grok.status"
  [ "$(head -n 1 "$d/reports/security.grok.md")" = "Verdict: pass" ]
}

@test "opencode-tokenlab: read tools only, no --auto, report is the last message from its verdict on" {
  fake_opencode
  d=$(prepared_run)
  OPENCODE_TOKENLAB_MODEL=DeepSeek-V4-Flash run tribunal run -s opencode-tokenlab "$d"
  [ "$status" -eq 0 ]
  for lens in simplicity functionality security maintainability; do
    grep -qx "$lens|opencode-tokenlab|ok|amd-tokenlab/DeepSeek-V4-Flash, opencode read tools only" "$d/reports/$lens.opencode-tokenlab.status"
  done
  [ "$(cat "$d/reports/security.opencode-tokenlab.md")" = "$(printf 'Verdict: pass\nNot checked: nothing.')" ]
  [ "$(grep -c -- '^run --standalone --archived --agent build -m amd-tokenlab/DeepSeek-V4-Flash --format json -- ' "$FAKE_LOG.opencode")" -eq 4 ]
  ! grep -q -- '--auto' "$FAKE_LOG.opencode"
  # The model list belongs to discovery, never to a lens.
  [ "$(wc -l <"$FAKE_LOG.opencode_models_env")" -eq 1 ]
  # The reviewed tree's own opencode config and ~/.claude never load.
  [ "$(sort -u "$FAKE_LOG.opencode_env")" = "project=1 claude=1" ]
  [ "$(sort -u "$FAKE_LOG.opencode_models_env")" = "project=1 claude=1" ]
  # Every tool denied first, then only the read tools allowed (last rule wins);
  # outside the worktree only the run directory's top files (diff, PR body),
  # not reports/ with the other seats' reports.
  p=$(cd "$d" && pwd -P)
  [ "$(head -n 1 "$FAKE_LOG.opencode_config" | jq -c '.permission')" \
    = '{"*":"deny","read":{"*":"allow","*.env":"deny","*.env.*":"deny"},"grep":"allow","glob":"allow","list":"allow","external_directory":{"*":"deny","'"$p"'/*":"allow","'"$p"'/*/*":"deny"}}' ]
}

@test "opencode: a last message without a verdict line stays whole and is rejected" {
  fake_opencode
  printf '#!/usr/bin/env bash\n[ "$1" = models ] && { echo amd-tokenlab/m; exit 0; }\necho %s\n' \
    "'{\"type\":\"text\",\"part\":{\"messageID\":\"m1\",\"type\":\"text\",\"text\":\"I could not read the diff.\"}}'" >"$FAKEBIN/opencode"
  d=$(prepared_run)
  OPENCODE_TOKENLAB_MODEL=m run tribunal run -s opencode-tokenlab "$d"
  [ "$status" -eq 0 ]
  grep -q '^security|opencode-tokenlab|did-not-report|no verdict on line 1' "$d/reports/security.opencode-tokenlab.status"
  [ "$(cat "$d/reports/security.opencode-tokenlab.md")" = "I could not read the diff." ]
}

@test "opencode-openrouter: the provider prefix is always added, even to OpenRouter's own ids" {
  fake_opencode
  d=$(prepared_run)
  OPENCODE_OPENROUTER_MODEL=openrouter/free run tribunal run -s opencode-openrouter "$d"
  [ "$status" -eq 0 ]
  grep -q '^security|opencode-openrouter|ok|openrouter/openrouter/free, ' "$d/reports/security.opencode-openrouter.status"
  [ "$(grep -c -- '-m openrouter/openrouter/free ' "$FAKE_LOG.opencode")" -eq 4 ]
}

@test "opencode: both providers run in one tribunal; a busy one fails its lenses with the reason, the other finishes" {
  fake_opencode
  # Token Lab answers 503 after OpenCode's retries; OpenRouter answers.
  printf '#!/usr/bin/env bash\ncase "$*" in *amd-tokenlab/*) FAKE_OPENCODE=busy ;; esac\nexport FAKE_OPENCODE\nexec "%s" "$@"\n' "$FAKEBIN/opencode.real" >"$FAKEBIN/opencode.wrap"
  mv "$FAKEBIN/opencode" "$FAKEBIN/opencode.real"; mv "$FAKEBIN/opencode.wrap" "$FAKEBIN/opencode"; chmod +x "$FAKEBIN/opencode"
  d=$(prepared_run)
  OPENCODE_TOKENLAB_MODEL=DeepSeek-V4-Flash OPENCODE_OPENROUTER_MODEL=v/m:free run tribunal run "$d"
  [ "$status" -eq 0 ]
  for lens in simplicity functionality security maintainability; do
    grep -qx "$lens|opencode-tokenlab|did-not-report|Token Lab busy or down, HTTP 503: The model is at capacity. Please try again later." "$d/reports/$lens.opencode-tokenlab.status"
    grep -q "^$lens|opencode-openrouter|ok|openrouter/v/m:free, " "$d/reports/$lens.opencode-openrouter.status"
  done
  grep -q '"state":"done"' "$d/status.json"
  grep -q '"dead":\["opencode-tokenlab"\]' "$d/status.json"
}

@test "opencode: failure reasons per error event, cleaned to one status line" {
  fake_opencode
  d=$(prepared_run)
  check() { # $1=FAKE_OPENCODE $2=expected status line tail
    FAKE_OPENCODE=$1 OPENCODE_OPENROUTER_MODEL=v/m:free run tribunal run -s opencode-openrouter "$d"
    [ "$status" -eq 0 ]
    [ "$(cat "$d/reports/security.opencode-openrouter.status")" = "security|opencode-openrouter|$2" ]
  }
  check limited "did-not-report|OpenRouter rate limit, HTTP 429: Rate limit exceeded."
  check bad "did-not-report|HTTP 400: Unknown model."
  check nostatus "did-not-report|connection refused"
  check dirty "did-not-report|OpenRouter busy or down, HTTP 502: upstream / failed second line"
  check silent "did-not-report|exit 1 (see security.opencode-openrouter.log)"
  check errorzero "did-not-report|OpenRouter busy or down, HTTP 503: Overloaded."
  grep -q '"state":"done"' "$d/status.json"
  jq -e . "$d/status.json" >/dev/null
}

@test "an invalid report is did-not-report and names the dead seat" {
  fake_codex
  d=$(prepared_run)
  FAKE_MODE=noverdict run tribunal run "$d"
  [ "$status" -eq 0 ]
  grep -q '^simplicity|codex|did-not-report|no verdict on line 1' "$d/reports/simplicity.codex.status"
  grep -q '"dead":\["codex"\]' "$d/status.json"
  # The band shows the seat's model and the failed cell's last log line.
  grep -q '"seat_info":{"codex":"gpt-6-astra, low, week usage unknown, read-only sandbox"}' "$d/status.json"
  grep -q '"status":"did-not-report","detail":"no verdict on line 1[^"]*","report":"[^"]*","ended":"20[0-9-]*T[0-9:]*Z","error":"Error: connection reset by peer"' "$d/status.json"
}

@test "codex-oss runs its four lenses one at a time, codex in parallel" {
  fake_codex; fake_plain ollama
  d=$(prepared_run)
  OLLAMA_REVIEWER_MODEL=m FAKE_SLEEP=1 run tribunal run -s codex-oss "$d"
  [ "$status" -eq 0 ]
  # Serialized: every start is followed by its end before the next start.
  [ "$(grep -c 'start oss' "$FAKE_LOG")" -eq 4 ]
  [ "$(tr '\n' ' ' <"$FAKE_LOG")" = "start oss end oss start oss end oss start oss end oss start oss end oss " ]
  : >"$FAKE_LOG"
  FAKE_SLEEP=1 run tribunal run -s codex "$d"
  # Parallel: all four start before the first ends.
  [ "$(head -n 4 "$FAKE_LOG" | grep -c 'start cloud')" -eq 4 ]
}

@test "a timeout with bytes gets one retry at one and a half times the cap, once per seat" {
  fake_codex
  d=$(prepared_run)
  FAKE_MODE=sleep RC_CAP_SECONDS=2 run tribunal run -s codex "$d"
  [ "$status" -eq 0 ]
  [ "$(cat "$d"/reports/*.codex.status | grep -c '3s cap hit after a retry, [0-9]* bytes of report and log$')" -eq 1 ]
  [ "$(cat "$d"/reports/*.codex.status | grep -c '|codex|timeout|')" -eq 4 ]
  grep -q '"cap":2' "$d/status.json"
}

@test "grok: a timeout counts the message stream, so it gets the retry" {
  cat >"$FAKEBIN/grok" <<'EOF'
#!/usr/bin/env bash
case "$*" in *"Reply with the single word OK."*) echo OK; exit 0 ;; esac
echo '{"type":"assistant","message":{"content":[{"type":"text","text":"reading"}]}}'
sleep 30
EOF
  chmod +x "$FAKEBIN/grok"
  d=$(prepared_run)
  RC_CAP_SECONDS=2 run tribunal run -s grok "$d"
  [ "$status" -eq 0 ]
  [ "$(cat "$d"/reports/*.grok.status | grep -c '3s cap hit after a retry, [1-9][0-9]* bytes of report and log$')" -eq 1 ]
}

@test "a turned-off codex seat reads no usage and prints no codex model" {
  fake_codex; fake_plain agy
  d=$(prepared_run)
  FAKE_CODEX_WEEK=12 REVIEW_BOARD_DISABLED_SEATS=codex run tribunal start -s codex,antigravity "$d"
  [ "$status" -eq 0 ]
  [[ "$output" != *codex-model* ]]
  [[ "$output" != *'"codex_model"'* ]]
  run tribunal wait "$d"
  ! grep -q codex_model "$d/status.json" || grep -q '"codex_model":""' "$d/status.json"
  grep -q 'turned off by REVIEW_BOARD_DISABLED_SEATS' "$d/status.json"
}

@test "start detaches, wait reports the end, runs.sh lists and shows it" {
  fake_codex
  d=$(prepared_run)
  run tribunal start "$d"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "codex-model|gpt-6-astra|low|week usage unknown" ]
  [[ "${lines[1]}" == started\|*\|"$d" ]]
  run tribunal wait "$d"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "state|done" ]
  [ "${#lines[@]}" -eq 5 ]
  id=$(basename "$d")
  run runs list
  [ "${lines[0]}" = "$id|feature|tribunal|done|4/4|$d" ]
  run runs show "$id"
  [ "${lines[0]}" = "dir|$d" ]
  [ "${lines[1]}" = "state|done|4/4" ]
  [[ "${lines[2]}" == functionality\|codex\|ok\|*\|"$d/reports/functionality.codex.md" ]]
  printf 'Verdict: pass\n' >"$d/report.md"
  run runs show "$id"
  [ "$output" = "dir|$d"$'\n'"report|$d/report.md" ]
}

@test "cancel stops a running tribunal and marks it cancelled" {
  fake_codex
  d=$(prepared_run)
  FAKE_MODE=sleep run tribunal start "$d"
  [ "$status" -eq 0 ]
  run runs cancel "$(basename "$d")"
  [[ "${lines[0]}" == cancelled\|* ]]
  grep -q '"state":"cancelled"' "$d/status.json"
  ! pgrep -f "$d/prompts" >/dev/null
}

@test "runs.sh: unknown id fails" {
  run runs show review-nope
  [ "$status" -eq 1 ]
  [[ "$output" == *"no run with id review-nope"* ]]
}

@test "codex-oss is skipped when the diff exceeds the model context" {
  fake_codex; fake_ollama_show
  d=$(prepared_run)
  bytes=$(wc -c <"$d/diff.patch" | tr -cd '0-9')
  small=$(( (bytes + 3) / 4 - 1 ))
  OLLAMA_REVIEWER_MODEL=m FAKE_NUM_CTX=$small run tribunal run -s codex-oss "$d"
  [ "$status" -eq 3 ]
  [[ "$output" == *"codex-oss|diff ~$((small + 1)) tokens exceeds m context of $small"* ]]
  [ ! -s "$FAKE_LOG" ]
  OLLAMA_REVIEWER_MODEL=m FAKE_NUM_CTX=$((small + 1)) run tribunal run -s codex-oss "$d"
  [ "$status" -eq 0 ]
  [ "$(grep -c 'start oss' "$FAKE_LOG")" -eq 4 ]
}

@test "codex-oss tells codex the served context and compacts at 3/4 of it" {
  fake_codex; fake_ollama_show
  d=$(prepared_run)
  OLLAMA_REVIEWER_MODEL=m FAKE_NUM_CTX=32768 run tribunal run -s codex-oss "$d"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^model_context_window=32768$' "$FAKE_LOG.config")" -eq 4 ]
  [ "$(grep -c '^model_auto_compact_token_limit=24576$' "$FAKE_LOG.config")" -eq 4 ]
}

@test "codex-oss ends a lens at the first compaction, with no retry" {
  fake_codex; fake_ollama_show
  d=$(prepared_run)
  OLLAMA_REVIEWER_MODEL=m FAKE_NUM_CTX=32768 FAKE_MODE=compact RC_CAP_SECONDS=20 run tribunal run -s codex-oss "$d"
  [ "$status" -eq 0 ]
  [ "$(cat "$d"/reports/*.codex-oss.status | grep -c '|codex-oss|did-not-report|context exhausted (32768 tokens), codex compacted')" -eq 4 ]
  [ ! -e "$d/reports/.retry-codex-oss" ]
  ! grep -q 'end oss' "$FAKE_LOG"
}

@test "codex-oss is skipped when 8 x the diff exceeds OLLAMA_REVIEWER_MAX_TOKENS" {
  fake_codex; fake_ollama_show
  d=$(prepared_run)
  bytes=$(wc -c <"$d/diff.patch" | tr -cd '0-9')
  tokens=$(( (bytes + 3) / 4 ))
  OLLAMA_REVIEWER_MODEL=m OLLAMA_REVIEWER_MAX_TOKENS=$((tokens * 8 - 1)) run tribunal run -s codex-oss "$d"
  [ "$status" -eq 3 ]
  [[ "$output" == *"codex-oss|diff ~$tokens tokens needs ~$((tokens * 8)) of context (8 x), over the $((tokens * 8 - 1)) codex-oss gets"* ]]
  [ ! -s "$FAKE_LOG" ]
  OLLAMA_REVIEWER_MODEL=m OLLAMA_REVIEWER_MAX_TOKENS=$((tokens * 8)) run tribunal run -s codex-oss "$d"
  [ "$status" -eq 0 ]
  [ "$(grep -c 'start oss' "$FAKE_LOG")" -eq 4 ]
}

@test "OLLAMA_REVIEWER_MAX_TOKENS caps the window codex gets, never raises it" {
  fake_codex; fake_ollama_show
  d=$(prepared_run)
  OLLAMA_REVIEWER_MODEL=m FAKE_NUM_CTX=131072 OLLAMA_REVIEWER_MAX_TOKENS=65536 run tribunal run -s codex-oss "$d"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^model_context_window=65536$' "$FAKE_LOG.config")" -eq 4 ]
  [ "$(grep -c '^model_auto_compact_token_limit=49152$' "$FAKE_LOG.config")" -eq 4 ]
  : >"$FAKE_LOG.config"
  OLLAMA_REVIEWER_MODEL=m FAKE_NUM_CTX=32768 OLLAMA_REVIEWER_MAX_TOKENS=65536 run tribunal run -s codex-oss "$d"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^model_context_window=32768$' "$FAKE_LOG.config")" -eq 4 ]
}

@test "codex-oss is skipped when a max variable is not a positive integer" {
  fake_codex; fake_ollama_show
  d=$(prepared_run)
  OLLAMA_REVIEWER_MODEL=m OLLAMA_REVIEWER_MAX_TOKENS=8k run tribunal run -s codex-oss "$d"
  [ "$status" -eq 3 ]
  [[ "$output" == *"codex-oss|OLLAMA_REVIEWER_MAX_TOKENS is not a positive integer"* ]]
  OLLAMA_REVIEWER_MODEL=m OLLAMA_REVIEWER_MAX_SECONDS=0 run tribunal run -s codex-oss "$d"
  [ "$status" -eq 3 ]
  [[ "$output" == *"codex-oss|OLLAMA_REVIEWER_MAX_SECONDS is not a positive integer"* ]]
  [ ! -s "$FAKE_LOG" ]
}

@test "codex-oss without OLLAMA_REVIEWER_MAX_SECONDS gives each lens the cap and the retry rule" {
  fake_codex; fake_ollama_show
  d=$(prepared_run)
  OLLAMA_REVIEWER_MODEL=m FAKE_MODE=sleep RC_CAP_SECONDS=2 run tribunal run -s codex-oss "$d"
  [ "$status" -eq 0 ]
  [ "$(cat "$d"/reports/*.codex-oss.status | grep -c '3s cap hit after a retry, [0-9]* bytes of report and log$')" -eq 1 ]
  [ "$(cat "$d"/reports/*.codex-oss.status | grep -c '|codex-oss|timeout|2s cap hit, ')" -eq 3 ]
}

@test "codex-oss shares OLLAMA_REVIEWER_MAX_SECONDS across its lenses, no retry" {
  fake_codex; fake_ollama_show
  d=$(prepared_run)
  t0=$(date +%s)
  OLLAMA_REVIEWER_MODEL=m OLLAMA_REVIEWER_MAX_SECONDS=12 FAKE_MODE=sleep RC_CAP_SECONDS=8 run tribunal run -s codex-oss "$d"
  [ "$status" -eq 0 ]
  # Budget 12 s: the first lens gets 12 / 4 = 3 s; the lane ends near 12 s, not 4 x 8 s.
  grep -q '|codex-oss|timeout|3s cap hit, [0-9]* bytes of report and log$' "$d/reports/simplicity.codex-oss.status"
  [ "$(cat "$d"/reports/*.codex-oss.status | grep -c '|codex-oss|timeout|')" -eq 4 ]
  ! grep -q 'after a retry' "$d"/reports/*.codex-oss.status
  [ ! -e "$d/reports/.retry-codex-oss" ]
  [ $(( $(date +%s) - t0 )) -lt 24 ]
}

@test "codex-oss passes no context when none is stated or ollama show fails" {
  fake_codex; fake_ollama_show
  d=$(prepared_run)
  OLLAMA_REVIEWER_MODEL=m run tribunal run -s codex-oss "$d"
  [ "$status" -eq 0 ]
  [ "$(grep -c 'start oss' "$FAKE_LOG")" -eq 4 ]
  ! grep -q 'context_window\|compact' "$FAKE_LOG.config"
  printf '#!/usr/bin/env bash\nexit 1\n' >"$FAKEBIN/ollama"
  : >"$FAKE_LOG"
  OLLAMA_REVIEWER_MODEL=m run tribunal run -s codex-oss "$d"
  [ "$status" -eq 0 ]
  [ "$(grep -c 'start oss' "$FAKE_LOG")" -eq 4 ]
  ! grep -q 'context_window\|compact' "$FAKE_LOG.config"
}

@test "codex-oss context: 4096 without num_ctx, capped at the trained length" {
  fake_codex; fake_ollama_show
  d=$(prepared_run)
  head -c 20000 /dev/zero | tr '\0' x >>"$d/diff.patch"
  OLLAMA_REVIEWER_MODEL=m run tribunal start -s codex-oss "$d"
  [ "$status" -eq 3 ]
  [[ "$output" == *"exceeds m context of 4096"* ]]
  OLLAMA_REVIEWER_MODEL=m OLLAMA_CONTEXT_LENGTH=1000 run tribunal start -s codex-oss "$d"
  [[ "$output" == *"exceeds m context of 1000"* ]]
  head -c 600000 /dev/zero | tr '\0' x >>"$d/diff.patch"
  OLLAMA_REVIEWER_MODEL=m FAKE_NUM_CTX=999999 run tribunal start -s codex-oss "$d"
  [ "$status" -eq 3 ]
  [[ "$output" == *"exceeds m context of 131072"* ]]
}

@test "codex-oss runs every lens on the selected server" {
  fake_codex; fake_ollama_show; fake_selector 'echo 127.0.0.1:11435'
  d=$(prepared_run)
  OLLAMA_REVIEWER_MODEL=m run tribunal run -s codex-oss "$d"
  [ "$status" -eq 0 ]
  [ "$(grep -c 'start oss' "$FAKE_LOG")" -eq 4 ]
  [ "$(grep -cx 'http://127.0.0.1:11435/v1' "$FAKE_LOG.base")" -eq 4 ]
  ! grep -vqx 'http://127.0.0.1:11435' "$FAKE_LOG.ollama_host"
}

@test "codex-oss is skipped with the selector's reason" {
  fake_codex; fake_ollama_show; fake_selector 'echo busy >&2; exit 1'
  d=$(prepared_run)
  OLLAMA_REVIEWER_MODEL=m run tribunal run -s codex-oss "$d"
  [ "$status" -eq 3 ]
  [[ "$output" == *"codex-oss|busy"* ]]
  [ ! -s "$FAKE_LOG" ]
}
