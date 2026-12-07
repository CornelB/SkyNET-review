#!/usr/bin/env bash
# opencode-openrouter seat: OpenRouter through OpenCode, read tools only.
# On when OPENCODE_OPENROUTER_MODEL names a model OpenCode lists for the
# provider (the key is OPENROUTER_API_KEY, read by OpenCode). Free endpoints
# may log prompts. Contract: lib/seat.sh; shared code: opencode-common.sh.
set -u
SEAT=opencode-openrouter
OC_PREFIX=openrouter
OC_MODEL_VAR=OPENCODE_OPENROUTER_MODEL
OC_NAME="OpenRouter"

# shellcheck source=opencode-common.sh
. "$(cd "$(dirname "$0")" && pwd)/opencode-common.sh"
seat_main "$@"
