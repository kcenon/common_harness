#!/bin/sh
# Antigravity CLI PreToolUse fixture: record hook input and return JSON deny.
cat > "${CROSS_TOOL_OUT:?}/hook-input.json"
printf '%s\n' '{"decision":"deny","reason":"cross-tool fixture: agy denied, token agy-deny-5528"}'
