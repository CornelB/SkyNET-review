#!/usr/bin/env bash
# opencode-tokenlab seat: AMD Token Lab through OpenCode, read tools only.
# On when OPENCODE_TOKENLAB_MODEL names a model OpenCode lists for the
# provider (the key is AMD_TOKENLAB_API_KEY, read by OpenCode). Contract:
# lib/seat.sh; shared code: opencode-common.sh.
set -u
SEAT=opencode-tokenlab
OC_PREFIX=amd-tokenlab
OC_MODEL_VAR=OPENCODE_TOKENLAB_MODEL
OC_NAME="Token Lab"

# shellcheck source=opencode-common.sh
. "$(cd "$(dirname "$0")" && pwd)/opencode-common.sh"
seat_main "$@"
