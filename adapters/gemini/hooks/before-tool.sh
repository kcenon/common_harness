#!/bin/bash
# before-tool.sh
# Gemini CLI entry for the core guards (#1124).
# Hook Type: Gemini BeforeTool, registered with the matcher "run_shell_command"
# Exit codes: 0 allow (no output), 2 block (the reason on stderr)
#
# Reads the hook input Gemini CLI writes on stdin, runs the bash core guards of
# core/guards/ as CLIs on tool_input.command, and answers with exit code 2 and
# a non-empty reason on stderr to block (docs/design/tool-neutral-layout.md,
# G4). No stdout is written on allow: Gemini CLI parses stdout as JSON on
# exit 0. Gemini CLI BeforeTool supports only "allow" and "deny"/"block" (no
# "ask"), so an ask verdict from a core guard is converted to a block with the
# reason and user-terminal guidance.
#
# Verdicts, merged as Claude Code and Codex merge hooks (block > ask > allow):
#   allow  exit 0, nothing on stdout or stderr. A note a guard writes with an
#          allow (the coarse-scan note, a merge-gate diagnostic) is dropped.
#   block  exit 2, the guard's reason on stderr.
#   ask    exit 2, the guard's reason and a line saying that the user has to
#          run the command: a Gemini CLI hook cannot ask. An ask with a remedy
#          (#1094) has a line with the remedy before that one.
# A missing core guard, input that cannot be read, a guard that ends without a
# verdict, or any other end of this script exits 2 with a reason (fail-closed).
#
# Guards, as global/settings.json registers them for Claude Code on POSIX:
#   dangerous-command-guard  every run_shell_command call
#   merge-gate-guard         a command that names "merge"; the guard applies its
#                            own gh pr merge test
# A tool call that is not run_shell_command (read_file, write_file, an MCP tool)
# is allowed: it has no command string for the guards.
#
# Layout: the core guards sit in guards/ beside this file once installed
# (~/.gemini/hooks/guards/), with their libraries in lib/ (~/.gemini/hooks/lib/);
# in the repository they are found three levels up, in core/guards/.

set -uo pipefail

GPT_ASK_NOTE="A Gemini CLI hook cannot ask for approval, so this command was blocked. If it is intended, the user has to run it in their own terminal."
# Put before the remedy of an ask that has one (#1094).
GPT_REMEDY_NOTE="To go on without the user, remove the concern and run the command again:"
GPT_VERDICT_GIVEN=0

# gpt_block <reason>: answer block and end. An empty reason is replaced, never
# sent.
gpt_block() {
    local reason="${1:-}"
    [ -n "$reason" ] || reason="gemini before-tool: blocked without a reason (fail-closed)"
    GPT_VERDICT_GIVEN=1
    printf '%s\n' "$reason" >&2
    exit 2
}

gpt_allow() {
    GPT_VERDICT_GIVEN=1
    exit 0
}

# Any end that is not one of the two answers above is a block with a reason.
gpt_exit() {
    local rc=$?
    [ "$GPT_VERDICT_GIVEN" = 1 ] && exit "$rc"
    printf '%s\n' "gemini before-tool: the entry ended without a verdict (exit $rc), blocking (fail-closed)" >&2
    exit 2
}
trap gpt_exit EXIT

command -v jq > /dev/null 2>&1 \
    || gpt_block "gemini before-tool: jq not found, so the hook input cannot be read; blocking (fail-closed)"

INPUT="$(cat)"
[ -n "$INPUT" ] || gpt_block "gemini before-tool: no hook input on stdin, blocking (fail-closed)"

jq -e 'type == "object"' > /dev/null 2>&1 <<< "$INPUT" \
    || gpt_block "gemini before-tool: hook input is not a JSON object, blocking (fail-closed)"

TOOL_NAME="$(jq -r '.tool_name // "" | strings' <<< "$INPUT" 2> /dev/null)" || TOOL_NAME=""
if [ -n "$TOOL_NAME" ] && [ "$TOOL_NAME" != "run_shell_command" ]; then
    gpt_allow
fi

if ! jq -e '.tool_input.command | type == "string"' > /dev/null 2>&1 <<< "$INPUT"; then
    gpt_block "gemini before-tool: a run_shell_command call without a tool_input.command string, blocking (fail-closed)"
fi
CMD="$(jq -r '.tool_input.command' <<< "$INPUT" 2> /dev/null)" \
    || gpt_block "gemini before-tool: tool_input.command could not be read, blocking (fail-closed)"
CWD="$(jq -r '.cwd // "" | strings' <<< "$INPUT" 2> /dev/null)" || CWD=""
[ -n "$CWD" ] || CWD="$PWD"

case "${BASH_SOURCE[0]}" in
    */*) GPT_DIR="${BASH_SOURCE[0]%/*}" ;;
    *) GPT_DIR="." ;;
esac
GPT_GUARDS="$GPT_DIR/guards"
[ -f "$GPT_GUARDS/dangerous-command-guard.sh" ] || GPT_GUARDS="$GPT_DIR/../../../core/guards"

BLOCKS=()
ASKS=()
REMEDIES=()

# gpt_run <guard> <args...>: runs one core guard as a CLI and files its verdict.
gpt_run() {
    local name="$1" core err remedy rc=0
    shift
    core="$GPT_GUARDS/$name.sh"
    if [ ! -f "$core" ]; then
        BLOCKS+=("$name: core guard missing (looked in $GPT_DIR/guards), blocking (fail-closed)")
        return
    fi
    # stderr is the reason; stdout carries an allow note, which is dropped, or
    # the remedy of an ask (#1094), which is read by a second run on an ask
    # only, so that an allow costs no more than before.
    err="$(bash "$core" "$@" 2>&1 > /dev/null)" || rc=$?
    case "$rc" in
        0) ;;
        2) BLOCKS+=("${err:-$name: blocked without a reason (fail-closed)}") ;;
        3)
            ASKS+=("${err:-$name: asks without a reason}")
            remedy="$(bash "$core" "$@" 2> /dev/null)" || true
            [ -z "$remedy" ] || REMEDIES+=("$remedy")
            ;;
        *) BLOCKS+=("$name: ended with exit $rc and no verdict, blocking (fail-closed)${err:+: $err}") ;;
    esac
}

gpt_run dangerous-command-guard "$CMD" "$CWD"
if [[ "$CMD" == *merge* ]]; then
    gpt_run merge-gate-guard "$CMD"
fi

if [ "${#BLOCKS[@]}" -gt 0 ]; then
    gpt_block "$(printf '%s\n' "${BLOCKS[@]}")"
fi
if [ "${#ASKS[@]}" -gt 0 ]; then
    if [ "${#REMEDIES[@]}" -gt 0 ]; then
        gpt_block "$(printf '%s\n' "${ASKS[@]}" "$GPT_REMEDY_NOTE ${REMEDIES[*]}" "$GPT_ASK_NOTE")"
    fi
    gpt_block "$(printf '%s\n' "${ASKS[@]}" "$GPT_ASK_NOTE")"
fi

gpt_allow
