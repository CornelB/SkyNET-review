---
description: List review-board runs or print a run's report, including seat reports available during a tribunal.
argument-hint: "[list | <run-id>]"
allowed-tools: Read, Bash(bash */review-board/scripts/runs.sh *)
---

Read review-board runs.

- `$ARGUMENTS` empty or `list`: list runs.
- `$ARGUMENTS` is a single run ID: show it.
- For any other arguments, show the usage. Direct cancellation requests to `/review-board:review-cancel <run-id>`.

## List

```
bash ${CLAUDE_PLUGIN_ROOT}/scripts/runs.sh list
```

One line per run, newest first: `<id>|<target>|<mode>|<state>|<done>/<total>|<run-dir>`. Show it as a table (id, target, mode, state, seats done/total, run directory). No output: say there are no runs and that `/review-board:review-run` starts one.

## Show

```
bash ${CLAUDE_PLUGIN_ROOT}/scripts/runs.sh show <run-id>
```

- The first line is `dir|<run-dir>`: print `Run directory: <run-dir>` first, whatever follows.
- `report|<path>`: Read that file and print it verbatim.
- Otherwise the next line is `state|<state>|<done>/<total>`, then one `<lens>|<seat>|<status>|<detail>|<report-path>` line per process so far. Print the state line, then for every `ok` line Read the report and print it under a `## <lens> / <seat>` heading, verbatim. List the other lines with their status and detail. Do not synthesize: that is `/review-board:review-run`'s job when the run ends.
- Exit 1: print its stderr line.
