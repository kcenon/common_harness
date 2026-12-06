#!/bin/sh
# Antigravity CLI PreToolUse fixture: record hook input and allow via JSON stdout.
cat > "${CROSS_TOOL_OUT:?}/hook-input.json"
printf '%s\n' '{"decision":"allow"}'
