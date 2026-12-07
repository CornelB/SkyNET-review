# review-board

One command that judges a change from four angles and returns one report. It runs locally with fresh-context Claude subagents, or as a tribunal of external AI coding harnesses that read the tree. Reports only: it changes no code, creates no branches and writes nothing inside the repository. It posts no comments unless you ask; then each 🔴 and 🟡 finding on a line of the PR's diff goes to the PR as an inline comment, and nothing else is posted.

## Lenses

In priority order. Each lens is one self-contained prompt in `prompts/lenses/`; the same text goes to the local subagent and to every seat.

| Lens | What it judges |
|------|----------------|
| `simplicity` | KISS: what the change can lose and still do its job. Dead code, yagni, hardening for load the repo does not have, wrappers, duplication. Never asks for more code. |
| `functionality` | Grumpy, no benefit of the doubt: business logic, edge cases, requirements, every PR and commit claim marked VERIFIED / FALSE / UNPROVABLE, every symbol, package, flag and path shown to exist, tests that really fail. |
| `security` | Read-only audit. Findings only above 80% confidence with a concrete attack path. |
| `maintainability` | Readability, naming against the repo's own conventions, docs and comments that describe what the code does. |

## Modes

Exclusive; pick one per run.

- **local** (default): one subagent per lens, in parallel, with only its lens prompt and the scope. Model: Fable at effort low; Opus xhigh when the desktop app reports the weekly Fable usage above 80%. The downgrade is announced before launch and named in the report header. `--effort=` overrides the effort.
- **tribunal** (`--tribunal`): every available seat runs every lens prompt in the worktree, detached in the background. Seats are blind to each other. Zero available seats aborts before anything runs.

Findings from two or more sources are `CONFIRMED`. A single-source finding is verified against the code or marked `UNCORROBORATED`. The verdict comes only from findings that survived verification. Claude sources count as one voice.

## Seats

Harnesses only, each in its own read-only or plan sandbox (OpenCode has none: a permission set denies every tool but the read tools), with no approval bypass and no passthrough flags. The diff leaves the machine only through a harness you installed.

| Seat | Available when |
|------|----------------|
| `codex` | `codex` on PATH. GPT-6 Astra low; GPT-6.1 Sol xhigh when the weekly Codex usage is above 60%; disabled while the 5h usage is at 90% or the week at 95% |
| `antigravity` | `agy` on PATH (runs with the plugin's own `scripts/seats/agy-settings.json`: read files only; writes, shell, URL reads and MCP denied; your agy settings file is not touched) |
| `grok` | `grok` on PATH |
| `claude-cli` | `claude` on PATH and logged in. Fable medium; Opus xhigh when the weekly Fable usage is above 80% |
| `kimi-cli` | `kimi` and `jq` on PATH |
| `cursor-cli` | `cursor-agent` on PATH |
| `opencode-tokenlab` | `opencode` and `jq` on PATH and `OPENCODE_TOKENLAB_MODEL` names a model `opencode models` lists as `amd-tokenlab/<model>` (it lists them only while `AMD_TOKENLAB_API_KEY` reaches OpenCode). AMD Token Lab through OpenCode; read, grep, glob and list only |
| `opencode-openrouter` | `opencode` and `jq` on PATH and `OPENCODE_OPENROUTER_MODEL` names a model `opencode models` lists as `openrouter/<model>` (only while `OPENROUTER_API_KEY` reaches OpenCode). OpenRouter through OpenCode; read, grep, glob and list only. Free endpoints may log prompts |
| `codex-oss` | `codex` and `ollama` on PATH and `OLLAMA_REVIEWER_MODEL` set, `OLLAMA_SELECTOR` (when set) does not refuse, the diff fits the model's context (with `OLLAMA_REVIEWER_MAX_TOKENS` set: 8 times the diff fits that window); its four runs go one at a time |

Wall-clock cap per process: 1200 s up to 6000 changed lines, 1800 s beyond. A timeout that was still producing output gets one retry at one and a half times the cap (1800 s, or 2700 s), once per seat. `codex-oss` follows the same rule, unless `OLLAMA_REVIEWER_MAX_SECONDS` is set: then its four runs share that budget, each getting the time left divided by the runs left, with no retry.

## Install (local)

```bash
claude plugin marketplace add /path/to/SkyNET-review
claude plugin install review-board@review-board-local
```

From GitHub it installs through [SkyNET-marketplace](https://github.com/CornelB/SkyNET-marketplace) as `SkyNET-review@SkyNET-marketplace`.

A tribunal spans turns. For a prompt-free run add once to `~/.claude/settings.json` `permissions.allow`:

```
"Bash(bash */review-board/scripts/prepare-run.sh *)",
"Bash(bash */review-board/scripts/run-tribunal.sh *)",
"Bash(bash */review-board/scripts/runs.sh *)"
```

## Use

```
/review-board:review-run 123
/review-board:review-run https://github.com/owner/repo/pull/123 --tribunal
/review-board:review-run
/review-board:review-run feature/branch --tribunal
/review-board:review-run feature/branch --effort=high
/review-board:review-status
/review-board:review-result
/review-board:review-result review-pr-123-20261015-101500
/review-board:review-cancel review-pr-123-20261015-101500
```

Targets: PR number or URL, or a branch. Nothing named: the current branch, that is, the commits on it that the default branch does not have. Uncommitted changes are never in scope. A PR is reviewed in a detached worktree pinned to the PR head OID, with an explicit `<merge-base>..<head>` range, and the worktree is removed at the end.

`/review-board:review-status` lists every seat as available or disabled with the reason, and the Claude and codex models that apply now. `/review-board:review-result` lists runs newest first with their run directories, prints a run's directory and report (or the seat reports so far while a tribunal runs). `/review-board:review-cancel <run-id>` cancels a running tribunal.

While a review runs, a `REVIEW` band above the prompt shows how many lens/seat processes finished (`2 of 16`, or `1 of 4` lens subagents in local mode), a line that fills with them, the run's clock and the latest process to end. Under that line it shows one row per seat (`local` in local mode) with the seat's model, its lenses done and its clock; each failed lens shows its reason and, for a tribunal, the last line of its log. When the run ends the band says how many reports came back ok for 20 seconds. The band is a Claude Code mod (`mods/review-band/`, loaded through `hooks/hooks.json`); for a tribunal it reads the run's `status.json` once a second, in local mode it follows the lens subagents from their start to the end of their turn, and it draws nothing when no review is live.

The same run also opens a `Review` side pane when it starts: the run's line, then each seat with one row per lens (its status and clock, and for a failed lens its reason and error). The pane keeps the last run's view, clocks stopped, until you close it or the next run starts. The band's `o · open pane` button reopens it.

## Environment

| Variable | Effect |
|----------|--------|
| `OLLAMA_REVIEWER_MODEL` | Enables the `codex-oss` seat with this local ollama model. |
| `OLLAMA_REVIEWER_MAX_SECONDS` | Optional. Total seconds for the four `codex-oss` runs, shared as the time left divided by the runs left, with no retry. Unset: each run gets the cap and the retry rule. |
| `OLLAMA_REVIEWER_MAX_TOKENS` | Optional. The context window codex is told for the `codex-oss` model, capped at what ollama serves (codex cannot raise ollama's `num_ctx`; set that on the model). `codex-oss` is skipped when 8 times the diff (about 4 bytes per token) exceeds the window: a lens fills that much with the prompt, the files it reads and tool output. Unset: the served context, and the seat is skipped only when the diff alone exceeds it. |
| `OLLAMA_SELECTOR` | Optional. The absolute path of an executable that names the Ollama server for the `codex-oss` seat: called as `<selector> review <model>` (10 s at most) for discovery and for each lens; prints `host:port` to run there, nothing for the default server, or exits non-zero to skip the seat with its last stderr line as the reason. It must not load, unload or pull models. Shared with skynet delegate (role `coding`); the full contract is in the SkyNET-agents spec `docs/specs/2026-11-20-ollama-selector.md`. |
| `REVIEW_BOARD_DISABLED_SEATS` | Seats turned off on this machine, separated by commas or spaces (e.g. `grok`). They show as disabled and never run. `codex` and `codex-oss` are separate names. Set it as an environment variable, e.g. in the `env` block of `~/.claude/settings.json` (new sessions only). |
| `CURSOR_CLI_MODEL`, `KIMI_CLI_MODEL` | Model for those seats; unset uses the CLI's default. |
| `OPENCODE_TOKENLAB_MODEL`, `OPENCODE_OPENROUTER_MODEL` | Turn on the `opencode-tokenlab` and `opencode-openrouter` seats with this model id, without the provider prefix (e.g. `DeepSeek-V4-Flash`, `vendor/name:free`, `openrouter/free`); the seat adds `amd-tokenlab/` or `openrouter/`. Unset: the seat is off; a provider key alone turns nothing on. The keys (`AMD_TOKENLAB_API_KEY`, `OPENROUTER_API_KEY`) are read by OpenCode, never by the plugin. A provider that stays busy (HTTP 5xx) or rate-limited (429) fails the lens with its error after OpenCode's own retries, about 90 s. |
| `CLAUDE_SCRATCHPAD`, `TMPDIR` | Parent of the default run directory, `<dir>/review-board/review-<target>-<ts>/`. |
| `XDG_STATE_HOME` | Where the run index lives (`review-board/runs.txt`, default `~/.local/state`). |
| `RC_CAP_SECONDS` | Pins the per-process cap instead of sizing it from the diff. |

A run directory holds `run.json`, `diff.patch`, `pr-body.md` (PR), `scope.md`, `prompts/<lens>.md`, `reports/<lens>.<seat>.md` with `.log` and `.status`, `status.json` and `report.md`.

## Layout

- `commands/` - `review-run`, `review-status`, `review-result`, `review-cancel`.
- `agents/<lens>-reviewer.md` - local lens subagents; each reads its assembled prompt file.
- `prompts/lenses/` - the four lens prompts.
- `skills/review-engine/SKILL.md` - hard constraints, run layout, seat contract and setup.
- `scripts/prepare-run.sh` - run directory, scope and prompt assembly. `scripts/pr-worktree.sh` - PR worktree.
- `scripts/run-tribunal.sh` - seat discovery and the detached tribunal. `scripts/runs.sh` - run listing.
- `scripts/seats/<seat>.sh` - one per seat; every CLI flag lives there.
- `mods/review-band/` - the progress band above the prompt and the `Review` side pane. `bun test` in that folder runs its tests. To type-check it, copy `types/claude-code.d.ts` from Claude Code's plugin-authoring skill (its path is printed when the skill loads) to `.claude/types/` at the repo root (gitignored), then run `bunx -p typescript tsc -p mods/review-band`.
- `tests/` - bats suite with fake CLIs. `bats tests`, `shellcheck` and the band's `bun test` run in CI on every push.

## Credits

- The engine and the `functionality` and `security` lenses grew out of the grumpy-review skill.
- Shape (seat contract, discovery, status and result commands, synthesis calibration) inspired by [claude-council](https://github.com/hex/claude-council).

## License

MIT.
