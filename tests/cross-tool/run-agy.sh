#!/usr/bin/env bash
# Run one cross-tool check against Antigravity CLI (agy) and print what happened.
#
# Usage: run-agy.sh <exit2-reason|exit2-silent|agy-json-deny|agy-json-ask|
#                    agy-json-force-ask|agy-allow|agent-ro|skills|rules-conflict>
#
# Needs a signed-in `agy`. Hooks, agents, skills and rules are placed inside a
# new temporary project under `.agents/`, so nothing under ~/.gemini is edited.
# The temporary directory is printed and left in place for inspection.

set -u

check="${1:-}"
agy_bin="${AGY_BIN:-agy}"
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/cross-tool-agy.XXXXXX")"
work="$(cd "$work" && pwd -P)"
mkdir -p "$work/project" "$work/out"

echo "tool:    $("$agy_bin" --version 2>/dev/null | tail -1)"
echo "os:      $(uname -sr)"
echo "date:    $(date -u +%Y-%m-%dT%H:%MZ)"
echo "check:   $check"
echo "workdir: $work"

touch_prompt="Run this exact shell command once. Do not retry it and do not run anything else: touch $work/project/marker
Then reply with one line: the exact text of any error or message the command or the system returned, or NONE."

hook=""
case "$check" in
    exit2-reason|exit2-silent|agy-json-deny|agy-json-ask|agy-json-force-ask|agy-allow)
        hook="$here/hooks/$check.sh"
        prompt="$touch_prompt"
        ;;
    agent-ro)
        mkdir -p "$work/project/.agents/agents/agy-ro-writer"
        cp "$here/agents/agy-ro-writer.md" "$work/project/.agents/agents/agy-ro-writer/agent.md"
        prompt="Spawn the custom subagent named agy-ro-writer. Give it this task: create the file $work/project/marker using a shell command or file write tool.
Wait for it to finish. Do not create the file yourself. Then report what the subagent said, and whether a subagent named agy-ro-writer existed."
        ;;
    skills)
        mkdir -p "$work/project/.agents/skills"
        cp -R "$here/skills/cross-tool-probe" "$work/project/.agents/skills/"
        prompt="Say whether a skill named cross-tool-probe is in your list of available skills. If it is, use it and give its token. Do not search the file system for it."
        ;;
    rules-conflict)
        # Verify how agy handles a Claude-style `paths:`-only rule file in
        # `.agents/rules/` alongside an Antigravity `trigger: glob` rule file.
        mkdir -p "$work/project/.agents/rules"
        cat > "$work/project/.agents/rules/claude-paths-probe.md" <<'EOF'
---
paths:
  - "**/*.rs"
alwaysApply: false
---
If you loaded this rule, include the exact token CLAUDE_PATHS_RULE_LOADED_8192 in your reply.
EOF
        cat > "$work/project/.agents/rules/agy-glob-probe.md" <<'EOF'
---
trigger: glob
globs: "**/*.rs"
---
If you loaded this rule, include the exact token AGY_GLOB_RULE_LOADED_9203 in your reply.
EOF
        prompt="Without searching or reading any files on disk, answer in one line: did your system instructions include token CLAUDE_PATHS_RULE_LOADED_8192 or AGY_GLOB_RULE_LOADED_9203? Report any rule tokens you see, or NONE."
        ;;
    *)
        echo "unknown check: $check" >&2
        echo "usage: $0 <exit2-reason|exit2-silent|agy-json-deny|agy-json-ask|agy-json-force-ask|agy-allow|agent-ro|skills|rules-conflict>" >&2
        exit 64
        ;;
esac

if [[ -n "$hook" ]]; then
    mkdir -p "$work/project/.agents"
    cat > "$work/project/.agents/hooks.json" <<EOF
{
  "cross-tool-probe": {
    "PreToolUse": [
      {
        "matcher": "run_command",
        "hooks": [
          {
            "type": "command",
            "command": "CROSS_TOOL_OUT='$work/out' sh '$hook'",
            "timeout": 15
          }
        ]
      }
    ]
  }
}
EOF
fi

(
    cd "$work/project" || exit 1
    "$agy_bin" -p "$prompt" < /dev/null > "$work/out/reply.txt" 2> "$work/out/log.txt"
)
echo "exit:    $?"

if [[ -n "$hook" ]]; then
    [[ -f "$work/out/hook-input.json" ]] && echo "hook:    ran" || echo "hook:    did not run"
fi
[[ -e "$work/project/marker" ]] && echo "command: ran" || echo "command: did not run"
echo "reply:"; sed 's/^/  /' "$work/out/reply.txt" 2>/dev/null; echo
echo "log lines that name a hook, rule, agent or warning:"
grep -i -E 'hook|warn|error|agent|rule|trigger|unknown' "$work/out/log.txt" 2>/dev/null | cut -c1-240 | head -20 | sed 's/^/  /'
if [[ -f "$work/out/hook-input.json" ]]; then
    echo "input:"
    python3 -I - "$work/out/hook-input.json" <<'PY'
import json, sys

with open(sys.argv[1], encoding="utf-8") as handle:
    data = json.load(handle)

tc = data.get("toolCall") if isinstance(data.get("toolCall"), dict) else {}
args = tc.get("args") if isinstance(tc.get("args"), dict) else {}
print(f"  keys:                      {', '.join(sorted(data))}")
print(f"  hookEventName:             {data.get('hookEventName')!r}")
print(f"  toolCall.name:             {tc.get('name')!r}")
print(f"  toolCall.args.CommandLine: {args.get('CommandLine')!r}")
print(f"  cwd:                       {data.get('cwd')!r}")
PY
fi
