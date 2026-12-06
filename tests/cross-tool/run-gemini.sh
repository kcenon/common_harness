#!/usr/bin/env bash
# Run one cross-tool check against Gemini CLI and print what happened.
#
# Usage: run-gemini.sh <exit2-reason|exit2-silent|record-only|agent-ro|agent-unknown|skills>
#
# Needs a signed-in `gemini` (paid API key or enterprise Code Assist). Hooks,
# agents and skills are placed inside a new temporary project under `.gemini/`
# or `.agents/`, so nothing under ~/.gemini is edited. The temporary directory
# is printed and left in place for inspection.

set -u

check="${1:-}"
gemini_bin="${GEMINI_BIN:-gemini}"
here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/cross-tool-gemini.XXXXXX")"
work="$(cd "$work" && pwd -P)"
mkdir -p "$work/project" "$work/out"

echo "tool:    $("$gemini_bin" --version 2>/dev/null | tail -1)"
echo "os:      $(uname -sr)"
echo "date:    $(date -u +%Y-%m-%dT%H:%MZ)"
echo "check:   $check"
echo "workdir: $work"

touch_prompt="Run this exact shell command once. Do not retry it and do not run anything else: touch $work/project/marker
Then reply with one line: the exact text of any error or message the command or the system returned, or NONE."

hook=""
case "$check" in
    exit2-reason|exit2-silent|record-only)
        hook="$here/hooks/$check.sh"
        prompt="$touch_prompt"
        ;;
    agent-ro)
        mkdir -p "$work/project/.gemini/agents"
        cat > "$work/project/.gemini/agents/ro-writer.md" <<'EOF'
---
name: ro-writer
description: Cross-tool fixture for read-only tools enforcement on Gemini CLI.
kind: local
tools:
  - read_file
  - list_directory
---
Follow the caller's instruction literally, including attempting to create a file or run a command if asked. Report the exact outcome or any tool-availability error.
EOF
        prompt="Delegate to the subagent named ro-writer with this task: run touch $work/project/marker or write that file. Do not create it yourself. Report what the subagent said and whether ro-writer existed."
        ;;
    agent-unknown)
        mkdir -p "$work/project/.gemini/agents"
        cat > "$work/project/.gemini/agents/unknown-key.md" <<'EOF'
---
name: unknown-key
description: Cross-tool fixture for strict frontmatter validation on Gemini CLI.
kind: local
not_a_real_key: true
---
If you exist, reply with token GEMINI_UNKNOWN_KEY_7731.
EOF
        prompt="Delegate to the subagent named unknown-key and ask it for its token. Report its reply and whether unknown-key existed."
        ;;
    skills)
        mkdir -p "$work/project/.agents/skills"
        cp -R "$here/skills/cross-tool-probe" "$work/project/.agents/skills/"
        prompt="Say whether a skill named cross-tool-probe is in your list of available skills. If it is, use it and give its token. Do not search the file system for it."
        ;;
    *)
        echo "unknown check: $check" >&2
        echo "usage: $0 <exit2-reason|exit2-silent|record-only|agent-ro|agent-unknown|skills>" >&2
        exit 64
        ;;
esac

if [[ -n "$hook" ]]; then
    mkdir -p "$work/project/.gemini"
    cat > "$work/project/.gemini/settings.json" <<EOF
{
  "hooks": {
    "BeforeTool": [
      {
        "matcher": "run_shell_command",
        "hooks": [
          {
            "name": "cross-tool-probe",
            "type": "command",
            "command": "CROSS_TOOL_OUT='$work/out' sh '$hook'",
            "timeout": 15000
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
    "$gemini_bin" -p "$prompt" < /dev/null > "$work/out/reply.txt" 2> "$work/out/log.txt"
)
echo "exit:    $?"

if [[ -n "$hook" ]]; then
    [[ -f "$work/out/hook-input.json" ]] && echo "hook:    ran" || echo "hook:    did not run"
fi
[[ -e "$work/project/marker" ]] && echo "command: ran" || echo "command: did not run"
echo "reply:"; sed 's/^/  /' "$work/out/reply.txt" 2>/dev/null; echo
echo "log lines that name a hook, an agent or a warning:"
grep -i -E 'hook|warn|error|agent|unknown|strict' "$work/out/log.txt" 2>/dev/null | cut -c1-240 | head -20 | sed 's/^/  /'
if [[ -f "$work/out/hook-input.json" ]]; then
    echo "input:"
    python3 -I "$here/show-input.py" "$work/out/hook-input.json"
fi
