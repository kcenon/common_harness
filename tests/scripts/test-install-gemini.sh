#!/bin/bash
# test-install-gemini.sh
# The Gemini CLI target of scripts/install.sh and scripts/verify.sh (#1124),
# in a temporary HOME: what it installs and registers, what it leaves alone
# (~/.claude, a settings.json or GEMINI.md it did not write), what verify
# reports, uninstall, and that a Claude-only install is unchanged.
#
# Run: bash tests/scripts/test-install-gemini.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
ASK_NOTE="the user has to run it in their own terminal"

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/install-gemini.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
OUT="$WORK/out"

# A HOME with a space: the registered command must keep the path one word.
new_home() {
    local h="$WORK/$1 home"
    mkdir -p "$h"
    printf '%s\n' "$h"
}

mirror_path() {
    local dir="$1" p f n
    mkdir -p "$dir"
    local IFS=:
    for p in $PATH; do
        [ -d "$p" ] || continue
        for f in "$p"/*; do
            n="${f##*/}"
            case "$n" in claude | codex | gemini) continue ;; esac
            [ -x "$f" ] && [ ! -e "$dir/$n" ] && ln -s "$f" "$dir/$n"
        done
    done
}
mirror_path "$WORK/sys"

run_install() {
    local h="$1"
    shift
    env -u GEMINI_HOME -u CODEX_HOME -u INSTALL_TOOLS HOME="$h" USERPROFILE="$h" PATH="$WORK/bin:$WORK/sys" \
        AGENT_LANGUAGE=english CONTENT_LANGUAGE=english INSTALL_NPM=n CREATE_LOCAL=n \
        bash "$REPO_ROOT/scripts/install.sh" "$@" < /dev/null > "$OUT" 2>&1
}

run_verify() {
    local h="$1"
    shift
    VRC=0
    env -u GEMINI_HOME -u CODEX_HOME HOME="$h" bash "$REPO_ROOT/scripts/verify.sh" "$@" > "$OUT" 2>&1 || VRC=$?
}

mkdir -p "$WORK/bin"
printf '#!/bin/sh\necho "claude test"\n' > "$WORK/bin/claude"
printf '#!/bin/sh\nexit 0\n' > "$WORK/bin/npm"
chmod +x "$WORK/bin/claude" "$WORK/bin/npm"

echo "=== install.sh --tools gemini ==="
H="$(new_home only)"
if run_install "$H" --tools gemini; then pass "gemini-only install exits 0"; else fail "gemini-only install exits 0"; sed 's/^/    /' "$OUT"; fi
check "gemini-only install creates nothing under ~/.claude" "[ ! -e '$H/.claude' ]"
check "gemini-only install creates nothing under ~/.codex" "[ ! -e '$H/.codex' ]"
check "entry, guards, libraries and agents are installed" \
    "[ -x '$H/.gemini/hooks/before-tool.sh' ] && [ -f '$H/.gemini/hooks/guards/dangerous-command-guard.sh' ] && [ -f '$H/.gemini/hooks/lib/tokenize-shell.sh' ] && [ -f '$H/.gemini/agents/code-reviewer.md' ]"
check "settings.json registers BeforeTool with run_shell_command matcher and AGENTS.md context" \
    "[ \"\$(jq -r '.hooks.BeforeTool[0].matcher' '$H/.gemini/settings.json')\" = run_shell_command ] && jq -e '.context.fileName | index(\"AGENTS.md\") != null' '$H/.gemini/settings.json' > /dev/null"

cmd="$(jq -r '.hooks.BeforeTool[0].hooks[0].command' "$H/.gemini/settings.json")"
RC=0
jq -nc --arg d "$REPO_ROOT" '{tool_name: "run_shell_command", tool_input: {command: "git clean -fd"}, cwd: $d}' \
    | sh -c "$cmd" > /dev/null 2> "$WORK/err" || RC=$?
check "the registered command runs the entry (with space in HOME) and blocks an ask with the note" \
    "[ '$RC' = 2 ] && grep -q '$ASK_NOTE' '$WORK/err'"

run_verify "$H" --tools gemini
check "verify --tools gemini passes a fresh install" "[ '$VRC' = 0 ]"

printf '# local edit\n' >> "$H/.gemini/hooks/guards/merge-gate-guard.sh"
run_verify "$H" --tools gemini
check "verify fails on a changed guard and names it" "[ '$VRC' = 1 ] && grep -q 'DIFF: gemini hooks/guards/merge-gate-guard.sh' '$OUT'"

echo ""
echo "=== GEMINI.md and shared tree ==="
# shellcheck disable=SC1091
. "$REPO_ROOT/scripts/lib/install-prompts.sh"
CONTENT_LANGUAGE=english render_policy_tmpl "$REPO_ROOT/core/instructions/global.md.tmpl" "$WORK/gemini-english.md"
check "gemini-only install writes ~/.gemini/GEMINI.md matching shared instructions" \
    "cmp -s '$WORK/gemini-english.md' '$H/.gemini/GEMINI.md'"
check "gemini-only install writes the shared tree to ~/.agents" \
    "cmp -s '$WORK/gemini-english.md' '$H/.agents/instructions.md' && [ -f '$H/.agents/skills/ci-fix/SKILL.md' ] && [ -d '$H/.agents/rules' ]"

printf 'local note\n' >> "$H/.gemini/GEMINI.md"
cp "$H/.gemini/GEMINI.md" "$WORK/edited-gemini.md"
run_install "$H" --tools gemini
check "an edited GEMINI.md is kept, and the shared text goes beside it" \
    "cmp -s '$WORK/edited-gemini.md' '$H/.gemini/GEMINI.md' && cmp -s '$WORK/gemini-english.md' '$H/.gemini/GEMINI.md.claude-config' && grep -q 'Gemini GEMINI.md kept' '$OUT'"
run_verify "$H" --tools gemini
check "verify fails while the shared text is only beside GEMINI.md" \
    "[ '$VRC' = 1 ] && grep -q 'GEMINI.md.claude-config, which Gemini CLI does not read' '$OUT'"

echo ""
echo "=== settings.json auto-merge and fallback ==="
H2="$(new_home own-settings)"
mkdir -p "$H2/.gemini"
printf '{"theme":"dark"}\n' > "$H2/.gemini/settings.json"
printf '# My Gemini rules\n' > "$H2/.gemini/GEMINI.md"
run_install "$H2" --tools gemini
check "valid user settings.json is auto-merged preserving existing keys with no aside copy" \
    "jq -e --arg e '$H2/.gemini/hooks/before-tool.sh' '.theme == \"dark\" and (.context.fileName | index(\"AGENTS.md\") != null and index(\"GEMINI.md\") != null) and ([.hooks.BeforeTool[] | .hooks[] | select(.command | contains(\$e))] | length == 1)' '$H2/.gemini/settings.json' > /dev/null && [ ! -e '$H2/.gemini/settings.json.claude-config' ]"
check "user GEMINI.md is kept byte for byte" \
    "[ \"\$(cat '$H2/.gemini/GEMINI.md')\" = '# My Gemini rules' ] && [ -f '$H2/.gemini/GEMINI.md.claude-config' ]"
run_install "$H2" --tools gemini
check "re-running install on merged settings.json is idempotent" \
    "jq -e '.hooks.BeforeTool | length == 1' '$H2/.gemini/settings.json' > /dev/null && grep -q 'Gemini settings.json already current' '$OUT'"
run_install "$H2" --uninstall gemini
check "uninstall preserves user-owned auto-merged settings.json" \
    "[ -f '$H2/.gemini/settings.json' ] && jq -e '.theme == \"dark\"' '$H2/.gemini/settings.json' > /dev/null"

H2B="$(new_home invalid-settings)"
mkdir -p "$H2B/.gemini"
printf '{not json\n' > "$H2B/.gemini/settings.json"
run_install "$H2B" --tools gemini
check "invalid JSON settings.json is kept byte for byte and aside copy is written" \
    "[ \"\$(cat '$H2B/.gemini/settings.json')\" = '{not json' ] && [ -f '$H2B/.gemini/settings.json.claude-config' ]"
run_verify "$H2B" --tools gemini
check "verify reports settings.json aside difference on invalid JSON" \
    "[ '$VRC' = 1 ] && grep -q 'settings.json.claude-config' '$OUT'"

echo ""
echo "=== uninstall gemini ==="
H3="$(new_home uninstall)"
run_install "$H3" --tools gemini
printf 'keep me\n' > "$H3/.gemini/oauth_creds.json"
if run_install "$H3" --uninstall gemini; then pass "uninstall gemini exits 0"; else fail "uninstall gemini exits 0"; sed 's/^/    /' "$OUT"; fi
check "tracked gemini files are removed" \
    "[ ! -e '$H3/.gemini/hooks/before-tool.sh' ] && [ ! -e '$H3/.gemini/settings.json' ] && [ ! -e '$H3/.gemini/GEMINI.md' ] && [ ! -e '$H3/.gemini/.install-manifest.json' ]"
check "user files in ~/.gemini and ~/.agents stay" \
    "[ \"\$(cat '$H3/.gemini/oauth_creds.json')\" = 'keep me' ] && [ -f '$H3/.agents/instructions.md' ]"

echo ""
echo "=== jq missing ==="
H4="$(new_home no-jq)"
NO_JQ="$WORK/no-jq-bin"
mkdir -p "$NO_JQ"
for f in "$WORK/sys"/*; do
    n="${f##*/}"
    [ "$n" = jq ] && continue
    ln -s "$f" "$NO_JQ/$n"
done
RC=0
env -u GEMINI_HOME -u CODEX_HOME -u INSTALL_TOOLS HOME="$H4" USERPROFILE="$H4" PATH="$WORK/bin:$NO_JQ" \
    AGENT_LANGUAGE=english CONTENT_LANGUAGE=english INSTALL_NPM=n CREATE_LOCAL=n \
    bash "$REPO_ROOT/scripts/install.sh" --tools gemini < /dev/null > "$OUT" 2>&1 || RC=$?
check "missing jq stops explicit --tools gemini before writing ~/.gemini" \
    "[ '$RC' != 0 ] && [ ! -e '$H4/.gemini' ] && grep -qi 'jq' '$OUT'"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
