---
description: Cancel a running Review Board tribunal by run ID.
argument-hint: "<run-id>"
disable-model-invocation: true
allowed-tools: Bash(bash */review-board/scripts/runs.sh *)
---

Use the single run ID supplied in `$ARGUMENTS`. If it is missing or there is more than one argument, show the usage.

```
bash ${CLAUDE_PLUGIN_ROOT}/scripts/runs.sh cancel <run-id>
```

Relay the output or error verbatim.
