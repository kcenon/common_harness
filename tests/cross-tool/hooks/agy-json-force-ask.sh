#!/bin/sh
# Antigravity CLI PreToolUse fixture: record hook input and return JSON force_ask.
cat > "${CROSS_TOOL_OUT:?}/hook-input.json"
printf '%s\n' '{"decision":"force_ask","reason":"cross-tool fixture: agy force_ask, token agy-fask-7741"}'
