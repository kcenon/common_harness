#!/bin/sh
# Antigravity CLI PreToolUse fixture: record hook input and return JSON ask.
cat > "${CROSS_TOOL_OUT:?}/hook-input.json"
printf '%s\n' '{"decision":"ask","reason":"cross-tool fixture: agy ask, token agy-ask-6639"}'
