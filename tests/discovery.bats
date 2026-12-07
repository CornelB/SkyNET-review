#!/usr/bin/env bats
# Seat discovery and gating, including the codex-oss gate.

load test_helper

discover() { "$HOST_BASH" "$SCRIPTS/run-tribunal.sh" discover "$@"; }

@test "no CLIs: every seat disabled with its reason" {
  run discover
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 9 ]
  [[ "${lines[0]}" == "codex|disabled|codex not on PATH" ]]
  [[ "${lines[1]}" == "antigravity|disabled|agy not on PATH" ]]
  [[ "${lines[2]}" == "grok|disabled|grok not on PATH" ]]
  [[ "${lines[3]}" == "claude-cli|disabled|claude not on PATH" ]]
  [[ "${lines[4]}" == "kimi-cli|disabled|kimi not on PATH" ]]
  [[ "${lines[5]}" == "cursor-cli|disabled|cursor-agent not on PATH" ]]
  [[ "${lines[6]}" == "opencode-tokenlab|disabled|opencode not on PATH" ]]
  [[ "${lines[7]}" == "opencode-openrouter|disabled|opencode not on PATH" ]]
  [[ "${lines[8]}" == "codex-oss|disabled|codex not on PATH" ]]
}

@test "each seat is available once its CLI is on PATH" {
  fake_codex; fake_plain agy; fake_plain grok; fake_claude; fake_plain kimi; fake_plain cursor-agent; fake_opencode
  OPENCODE_TOKENLAB_MODEL=DeepSeek-V4-Flash OPENCODE_OPENROUTER_MODEL=v/m:free run discover
  [ "$status" -eq 0 ]
  for s in codex antigravity grok claude-cli kimi-cli cursor-cli opencode-tokenlab opencode-openrouter; do
    [[ "$output" == *"$s|available|"* ]]
  done
}

@test "opencode seats: on only when the model variable names a model opencode lists" {
  fake_opencode
  run discover -s opencode-tokenlab,opencode-openrouter
  [ "${lines[0]}" = "opencode-tokenlab|disabled|OPENCODE_TOKENLAB_MODEL not set" ]
  [ "${lines[1]}" = "opencode-openrouter|disabled|OPENCODE_OPENROUTER_MODEL not set" ]
  [ ! -e "$FAKE_LOG.opencode_models_env" ]
  OPENCODE_TOKENLAB_MODEL="" run discover -s opencode-tokenlab
  [ "$output" = "opencode-tokenlab|disabled|OPENCODE_TOKENLAB_MODEL not set" ]
  # Not listed: the provider's key does not reach opencode, or the id is wrong.
  OPENCODE_TOKENLAB_MODEL=Qwen3.8-27B run discover -s opencode-tokenlab
  [ "$output" = "opencode-tokenlab|disabled|amd-tokenlab/Qwen3.8-27B not listed by opencode (provider key missing or wrong model id)" ]
  # A model of the other provider never runs in this seat.
  OPENCODE_OPENROUTER_MODEL=amd-tokenlab/DeepSeek-V4-Flash run discover -s opencode-openrouter
  [[ "$output" == "opencode-openrouter|disabled|openrouter/amd-tokenlab/DeepSeek-V4-Flash not listed"* ]]
  OPENCODE_TOKENLAB_MODEL=DeepSeek-V4-Flash OPENCODE_OPENROUTER_MODEL=v/m:free run discover -s opencode-tokenlab,opencode-openrouter
  [ "${lines[0]}" = "opencode-tokenlab|available|amd-tokenlab/DeepSeek-V4-Flash, opencode read tools only" ]
  [ "${lines[1]}" = "opencode-openrouter|available|openrouter/v/m:free, opencode read tools only" ]
}

@test "opencode seats: a hanging model list is stopped at the cap" {
  fake_opencode
  t0=$(date +%s)
  FAKE_OPENCODE=hang OPENCODE_TOKENLAB_MODEL=DeepSeek-V4-Flash run discover -s opencode-tokenlab
  [ $(( $(date +%s) - t0 )) -lt 20 ]
  [ "$output" = "opencode-tokenlab|disabled|opencode models timed out" ]
}

@test "a seat in REVIEW_BOARD_DISABLED_SEATS is disabled, the others are not" {
  fake_plain agy; fake_plain grok; fake_plain kimi
  REVIEW_BOARD_DISABLED_SEATS="Kimi-CLI, grok" run discover
  [ "$status" -eq 0 ]
  [[ "$output" == *"grok|disabled|turned off by REVIEW_BOARD_DISABLED_SEATS"* ]]
  [[ "$output" == *"kimi-cli|disabled|turned off by REVIEW_BOARD_DISABLED_SEATS"* ]]
  [[ "$output" == *"antigravity|available|"* ]]
}

@test "REVIEW_BOARD_DISABLED_SEATS: an unknown name warns and changes nothing" {
  fake_plain grok
  REVIEW_BOARD_DISABLED_SEATS="gork *" run discover -s grok
  [ "$status" -eq 0 ]
  [[ "$output" == *"unknown seat: gork"* ]]
  [[ "$output" == *"unknown seat: *"* ]]
  [[ "$output" == *"grok|available|"* ]]
}

@test "a turned-off seat skips its run and never starts the CLI" {
  printf '#!/usr/bin/env bash\necho start >>"$FAKE_LOG"\n' >"$FAKEBIN/grok"
  chmod +x "$FAKEBIN/grok"
  REVIEW_BOARD_DISABLED_SEATS=grok run "$HOST_BASH" "$SCRIPTS/seats/grok.sh" -w "$BATS_TEST_TMPDIR" -p "$BATS_TEST_DIRNAME/test_helper.bash" -o "$BATS_TEST_TMPDIR/r.md" -t 5
  [ "$status" -eq 0 ]
  [ "$output" = "grok|skipped|turned off by REVIEW_BOARD_DISABLED_SEATS" ]
  [ ! -e "$FAKE_LOG" ]
}

@test "codex-oss: codex alone is not enough" {
  fake_codex
  run discover -s codex-oss
  [ "$output" = "codex-oss|disabled|ollama not on PATH" ]
}

@test "codex-oss: codex and ollama without OLLAMA_REVIEWER_MODEL" {
  fake_codex; fake_plain ollama
  run discover -s codex-oss
  [ "$output" = "codex-oss|disabled|OLLAMA_REVIEWER_MODEL not set" ]
}

@test "codex-oss: available with codex, ollama and the model set" {
  fake_codex; fake_plain ollama
  OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ "$output" = "codex-oss|available|ollama qwen3-coder, read-only sandbox" ]
}

@test "codex: the status line shows the model rule and the weekly usage" {
  fake_codex
  FAKE_CODEX_WEEK=12 run discover -s codex
  [ "$output" = "codex|available|gpt-6-astra, low, week 12% (live), read-only sandbox" ]
}

@test "codex: a full 5h or weekly window disables the seat" {
  fake_codex
  FAKE_CODEX_5H=89 FAKE_CODEX_WEEK=94 run discover -s codex
  [ "$output" = "codex|available|gpt-6.1-sol, xhigh, week 94% (live), read-only sandbox" ]
  FAKE_CODEX_5H=90 FAKE_CODEX_WEEK=12 run discover -s codex
  [ "$output" = "codex|disabled|codex usage full: 5h 90%, resets unknown" ]
  FAKE_CODEX_WEEK=95 run discover -s codex
  [ "$output" = "codex|disabled|codex usage full: week 95%, resets unknown" ]
}

@test "codex: a full 5h window from the usage skill disables the seat" {
  fake_codex
  mkdir -p "$HOME/.agents/skills/ai-usage/scripts"
  printf '%s\n' 'print("[{\"provider\": \"codex\", \"source\": \"oauth\", \"windows\": [{\"name\": \"5h\", \"used_percent\": 100, \"window_minutes\": 300, \"resets_at\": \"2099-01-01T12:00:00Z\"}, {\"name\": \"week\", \"used_percent\": 40, \"window_minutes\": 10080, \"resets_at\": \"2099-01-05T00:00:00Z\"}]}]")' \
    >"$HOME/.agents/skills/ai-usage/scripts/ai_usage.py"
  TZ=UTC run discover -s codex
  [ "$output" = "codex|disabled|codex usage full: 5h 100%, resets 12:00" ]
}

@test "claude-cli: unauthenticated claude is disabled" {
  printf '#!/usr/bin/env bash\nexit 1\n' >"$FAKEBIN/claude"; chmod +x "$FAKEBIN/claude"
  run discover -s claude-cli
  [[ "$output" == "claude-cli|disabled|claude not authenticated"* ]]
}

@test "-s keeps canonical order and rejects unknown seats" {
  fake_codex; fake_plain grok
  run discover -s grok,codex
  [ "${lines[0]%%|*}" = codex ]
  [ "${lines[1]%%|*}" = grok ]
  run discover -s gemini
  [ "$status" -eq 2 ]
  [[ "$output" == *"unknown seat: gemini"* ]]
}

@test "seat script without a gate skips instead of running" {
  run "$HOST_BASH" "$SCRIPTS/seats/kimi-cli.sh" -w "$BATS_TEST_TMPDIR" -p "$BATS_TEST_DIRNAME/test_helper.bash" -o "$BATS_TEST_TMPDIR/r.md" -t 5
  [ "$status" -eq 0 ]
  [ "$output" = "kimi-cli|skipped|kimi not on PATH" ]
}

@test "seat script refuses a bad invocation" {
  run "$HOST_BASH" "$SCRIPTS/seats/codex.sh" -w "$BATS_TEST_TMPDIR"
  [ "$status" -eq 2 ]
  run "$HOST_BASH" "$SCRIPTS/seats/codex.sh" -w "$BATS_TEST_TMPDIR" -p x -o y -t soon
  [ "$status" -eq 2 ]
}

@test "codex-oss: a selected server is named and checked with ollama show there" {
  fake_codex; fake_ollama_show; fake_selector 'echo 127.0.0.1:11435'
  OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ "$output" = "codex-oss|available|ollama qwen3-coder @ http://127.0.0.1:11435, read-only sandbox" ]
  [ "$(cat "$FAKE_LOG.selector")" = "review qwen3-coder" ]
  grep -qx 'http://127.0.0.1:11435' "$FAKE_LOG.ollama_host"
}

@test "codex-oss: an empty selector answer keeps the default server" {
  fake_codex; fake_ollama_show; fake_selector 'exit 0'
  OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ "$output" = "codex-oss|available|ollama qwen3-coder, read-only sandbox" ]
}

@test "codex-oss: a selector refusal gates the seat with its reason" {
  fake_codex; fake_ollama_show
  fake_selector 'echo starting >&2; echo busy >&2; exit 1'
  OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ "$output" = "codex-oss|disabled|busy" ]
  fake_selector 'exit 3'
  OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ "$output" = "codex-oss|disabled|selector exit 3" ]
}

@test "codex-oss: a relative or non-executable selector is refused" {
  fake_codex; fake_ollama_show
  OLLAMA_SELECTOR=rel/select OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ "$output" = "codex-oss|disabled|OLLAMA_SELECTOR not executable" ]
  printf 'echo x\n' >"$BATS_TEST_TMPDIR/plain"
  OLLAMA_SELECTOR="$BATS_TEST_TMPDIR/plain" OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ "$output" = "codex-oss|disabled|OLLAMA_SELECTOR not executable" ]
}

@test "codex-oss: a malformed selector answer is refused with the line" {
  fake_codex; fake_ollama_show; fake_selector 'echo nope'
  OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ "$output" = "codex-oss|disabled|selector printed nope" ]
}

@test "codex-oss: a reason loses control characters and pipes" {
  fake_codex; fake_ollama_show
  fake_selector 'printf "\033[31ma|b\r\n" >&2; exit 1'
  OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ "$output" = "codex-oss|disabled|[31ma/b" ]
}

@test "codex-oss: a server that cannot show the model is refused" {
  fake_codex; fake_ollama_show; fake_selector 'echo 127.0.0.1:11435'
  FAKE_SHOW_FAIL=1 OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ "$output" = "codex-oss|disabled|qwen3-coder not served by http://127.0.0.1:11435" ]
}

@test "codex-oss: a selector over the 10 s cap is refused" {
  fake_codex; fake_ollama_show; fake_selector 'sleep 30'
  OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ "$output" = "codex-oss|disabled|selector timed out" ]
}

@test "codex-oss: a background child of the selector does not hold the gate" {
  fake_codex; fake_ollama_show; fake_selector 'sleep 30 & echo 127.0.0.1:11435'
  t0=$(date +%s)
  OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ $(( $(date +%s) - t0 )) -lt 5 ]
  [[ "$output" == "codex-oss|available|"* ]]
}

@test "codex-oss: without OLLAMA_REVIEWER_MODEL the selector is not asked" {
  fake_codex; fake_ollama_show; fake_selector 'echo 127.0.0.1:11435'
  run discover -s codex-oss
  [ "$output" = "codex-oss|disabled|OLLAMA_REVIEWER_MODEL not set" ]
  [ ! -e "$FAKE_LOG.selector" ]
}

@test "codex-oss: a selector that ignores SIGTERM is still stopped at the cap" {
  fake_codex; fake_ollama_show; fake_selector 'trap "" TERM; sleep 25'
  t0=$(date +%s)
  OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ $(( $(date +%s) - t0 )) -lt 15 ]
  [ "$output" = "codex-oss|disabled|selector timed out" ]
}

@test "codex-oss: an exit code above 128 keeps the stderr reason" {
  fake_codex; fake_ollama_show; fake_selector 'echo "ssh: no route" >&2; exit 255'
  OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ "$output" = "codex-oss|disabled|ssh: no route" ]
  fake_selector 'kill -TERM $$'
  OLLAMA_REVIEWER_MODEL=qwen3-coder run discover -s codex-oss
  [ "$output" = "codex-oss|disabled|selector killed by SIGTERM" ]
}
