# OpenCode provider seats

Applies to SkyNET-review: the tribunal seats, `scripts/seats/`, `scripts/lib/`, `tests/`, `README.md`, `docs/DESIGN.md`, `skills/review-engine/SKILL.md`, the plugin manifests.

Companion change: SkyNET-agents spec `docs/specs/2026-12-07-opencode-providers.md` (the same providers as delegation backends, same names).

## Problem

The seat `tokenlab` runs AMD Token Lab through OpenCode. OpenCode also reaches OpenRouter. A seat per provider written as a full script copies the OpenCode code for every provider.

## Goal

OpenCode is the harness; Token Lab and OpenRouter are providers behind it. The operator turns each provider's seat on by setting its model variable. None, one or both can be active in one tribunal. The OpenCode code (job config, gate, stream parsing, failure reasons) exists once.

## Seats

1. Two seats, `opencode-tokenlab` and `opencode-openrouter`. Each `scripts/seats/<seat>.sh` sets `SEAT`, the provider prefix, the model variable and the provider's display name, then sources `scripts/seats/opencode-common.sh`, which defines the seat functions. Every OpenCode flag lives in `scripts/seats/`, as the seat contract requires.
2. Provider table:

   | Seat | OpenCode prefix | Model variable | Display name |
   |------|-----------------|----------------|--------------|
   | `opencode-tokenlab` | `amd-tokenlab` | `OPENCODE_TOKENLAB_MODEL` | Token Lab |
   | `opencode-openrouter` | `openrouter` | `OPENCODE_OPENROUTER_MODEL` | OpenRouter |

3. The model variable holds the provider's model id without the prefix, e.g. `DeepSeek-V4-Flash` or `vendor/name:free`. The seat always runs `<prefix>/<id>`; OpenRouter's own ids (`openrouter/free`) therefore run as `openrouter/openrouter/free`, which is how OpenCode lists them. A `#variant` suffix is not supported.
4. No default model. Unset or empty variable: the seat is disabled with `<VARIABLE> not set`. Holding a provider key alone turns nothing on.
5. `RC_SEATS` drops `tokenlab` and adds both seats after `cursor-cli`, before `codex-oss`. `tokenlab.sh` is deleted.

## Gate

In order, first failure wins:

1. Windows shells (`uname -s` MINGW, MSYS or CYGWIN): disabled, `not supported on Windows shells (paths)`. The job config passes POSIX paths that a native OpenCode does not match.
2. `opencode` on PATH, else `opencode not on PATH`.
3. `jq` on PATH, else `jq not on PATH (needed to read opencode's stream)`.
4. Model variable set and not empty, else `<VARIABLE> not set`.
5. Discovery only (`-c`; the worker discovers seconds before the cells start, as grok's pre-flight belongs to the run): `opencode models --standalone` under `rc_run_capped 10` with `RC_CAP_SIGNAL=KILL`, stdout and stderr to temp files, `\r` removed, lists `<prefix>/<id>` as a whole line. Else `<prefix>/<id> not listed by opencode (provider key missing or wrong model id)`; cap hit: `opencode models timed out`. OpenCode lists a provider's models only when its key reaches OpenCode (verified 2026-12-07: `amd-tokenlab` 7 models with the key and none without; `openrouter` 335 and none; 0.8 s each). The seat never reads or names a key.

## Invocation

- Environment: `OPENCODE_CONFIG_PROJECT_DISABLE=1` (the reviewed tree's `opencode.json` and `.opencode/` never load; verified that a repo `opencode.json` otherwise re-allows `edit`), `OPENCODE_DISABLE_CLAUDE_CODE=1` (no `~/.claude` instructions or skills in the prompt that leaves the machine), `OPENCODE_CONFIG_CONTENT=<job config>`. The gate's `models` call gets the first two as well.
- `opencode run --standalone --archived --agent build -m <prefix>/<id> --format json -- <prompt>`. No `--auto`.
- Job config: deny `*`; allow `read` except `*.env` and `*.env.*`, `grep`, `glob`, `list`; `external_directory` deny `*`, allow `<run-dir>/*`, deny `<run-dir>/*/*` (OpenCode checks the parent directory of a path as `<dir>/*`; verified: the diff in the run directory is readable, `reports/` is not). The run directory is the parent of the prompt file's folder.
- The operator's global OpenCode config still loads; it is the operator's own.
- Report: the text parts of the last assistant message in the JSON stream, from the first line that starts with `Verdict:` (after markdown markers); without such a line the text stays whole and the launcher rejects it.

## Failures

- OpenCode retries HTTP 5xx and 429 itself and gives up after about 80 to 90 s with an `error` event and exit 1 (verified against a fake endpoint for a persistent 503 and a persistent 429). A seat never holds a cell to the cap on a provider outage.
- Reason, from the last `error` event: 5xx `<Display name> busy or down, HTTP <status>: <message>`; 429 `<Display name> rate limit, HTTP 429: <message>`; other status `HTTP <status>: <message>`; no status: the message alone. No error event: the default `exit <code>`.
- The reason is cleaned for the one-line status and `status.json`: control characters removed, `|` turned into `/`, last non-empty line, at most 300 characters (the `ollama_reason` filter, moved to `common.sh` as `rc_reason`).
- An error event with an empty report counts as a failure even when OpenCode exits 0.

## Tests (bats, fake `opencode` that answers `models` and `run`, no network)

- Discovery with no CLIs lists both seats disabled with `opencode not on PATH`.
- Per seat: variable unset or empty disables; a model the fake does not list disables with the not-listed reason; a listed model is available and `seat_describe` names `<prefix>/<id>`; `openrouter/free` runs as `openrouter/openrouter/free`.
- Gate: `models` that hangs is stopped at the cap with `opencode models timed out`; its output never reaches the seat's stdout line; the lens run does not call `models`.
- Invocation: flags, model, no `--auto`, both disable variables set, exact job config JSON.
- Report from the verdict line on; no verdict line stays whole and is rejected.
- 5xx, 429, other status, no status, no error event: each reason; a multi-line message with `|` gives one clean line; another seat in the same run finishes ok.
- An error event with exit 0 and no text fails.

## Docs and release

README seat and environment tables and the harness sentence; `docs/DESIGN.md` and `skills/review-engine/SKILL.md` seat sections; plugin descriptions. Release 0.10.0.

## Not changed

Launcher, band, status format, cap and retry rules.
