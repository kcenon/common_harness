#!/bin/bash
# test-install-antigravity.sh
# The Antigravity CLI (agy) target of scripts/install.sh and scripts/verify.sh
# (#1147), in a temporary HOME: what it installs (--tools antigravity and agy
# alias), what it leaves alone (~/.claude, ~/.codex, ~/.gemini/settings.json,
# hooks.json, config.json, user AGENTS.md), coexistence with gemini, what
# verify reports, and uninstall.
#
# Run: bash tests/scripts/test-install-antigravity.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/install-antigravity.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
OUT="$WORK/out"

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
            case "$n" in claude | codex | gemini | agy) continue ;; esac
            [ -x "$f" ] && [ ! -e "$dir/$n" ] && ln -s "$f" "$dir/$n"
        done
    done
}
mirror_path "$WORK/sys"

run_install() {
    local h="$1"
    shift
    env -u ANTIGRAVITY_HOME -u GEMINI_HOME -u CODEX_HOME -u INSTALL_TOOLS HOME="$h" USERPROFILE="$h" \
        PATH="$WORK/bin:$WORK/sys" AGENT_LANGUAGE=english CONTENT_LANGUAGE=english INSTALL_NPM=n CREATE_LOCAL=n \
        bash "$REPO_ROOT/scripts/install.sh" "$@" < /dev/null > "$OUT" 2>&1
}

run_verify() {
    local h="$1"
    shift
    VRC=0
    env -u ANTIGRAVITY_HOME -u GEMINI_HOME -u CODEX_HOME HOME="$h" PATH="$WORK/bin:$WORK/sys" \
        bash "$REPO_ROOT/scripts/verify.sh" "$@" > "$OUT" 2>&1 || VRC=$?
}

mkdir -p "$WORK/bin"
printf '#!/bin/sh\necho "claude test"\n' > "$WORK/bin/claude"
printf '#!/bin/sh\nexit 0\n' > "$WORK/bin/npm"
chmod +x "$WORK/bin/claude" "$WORK/bin/npm"

echo "=== install.sh --tools antigravity ==="
H="$(new_home only)"
if run_install "$H" --tools antigravity; then pass "antigravity-only install exits 0"; else fail "antigravity-only install exits 0"; sed 's/^/    /' "$OUT"; fi
check "antigravity-only install creates nothing under ~/.claude or ~/.codex" \
    "[ ! -e '$H/.claude' ] && [ ! -e '$H/.codex' ]"
check "antigravity-only install creates no Gemini settings.json or GEMINI.md" \
    "[ ! -e '$H/.gemini/settings.json' ] && [ ! -e '$H/.gemini/GEMINI.md' ] && [ ! -e '$H/.gemini/.install-manifest.json' ]"
check "agents/<name>/agent.md, AGENTS.md and .install-manifest-agy.json are installed without hooks.json" \
    "[ -f '$H/.gemini/config/agents/code-reviewer/agent.md' ] && [ -f '$H/.gemini/config/agents/analyst/agent.md' ] && [ -f '$H/.gemini/config/AGENTS.md' ] && [ -f '$H/.gemini/config/.install-manifest-agy.json' ] && [ ! -e '$H/.gemini/config/hooks.json' ]"

run_verify "$H" --tools antigravity
check "verify --tools antigravity passes a fresh install" "[ '$VRC' = 0 ]"

printf '\n# local edit\n' >> "$H/.gemini/config/agents/code-reviewer/agent.md"
run_verify "$H" --tools antigravity
check "verify fails on a changed agent role and names it" \
    "[ '$VRC' = 1 ] && grep -q 'DIFF: antigravity agents/code-reviewer/agent.md' '$OUT'"
cp "$REPO_ROOT/adapters/antigravity/agents/code-reviewer/agent.md" "$H/.gemini/config/agents/code-reviewer/agent.md"

echo ""
echo "=== agy alias and manifest auto-detection ==="
HA="$(new_home alias)"
if run_install "$HA" --tools agy; then pass "--tools agy alias exits 0"; else fail "--tools agy alias exits 0"; sed 's/^/    /' "$OUT"; fi
check "--tools agy normalizes to antigravity and writes ~/.gemini/config" \
    "grep -q 'Tools: antigravity' '$OUT' && [ -f '$HA/.gemini/config/AGENTS.md' ] && [ -f '$HA/.gemini/config/.install-manifest-agy.json' ]"
run_verify "$HA" --tools agy
check "verify --tools agy passes" "[ '$VRC' = 0 ]"
run_verify "$HA"
check "verify without --tools auto-detects antigravity manifest and passes" \
    "[ '$VRC' = 0 ] && grep -q 'Tools: antigravity' '$OUT'"

echo ""
echo "=== AGENTS.md, hooks.json and config.json preservation ==="
# shellcheck disable=SC1091
. "$REPO_ROOT/scripts/lib/install-prompts.sh"
CONTENT_LANGUAGE=english render_policy_tmpl "$REPO_ROOT/core/instructions/global.md.tmpl" "$WORK/agy-english.md"
check "installed AGENTS.md and ~/.agents/instructions.md match shared instructions" \
    "cmp -s '$WORK/agy-english.md' '$H/.gemini/config/AGENTS.md' && cmp -s '$WORK/agy-english.md' '$H/.agents/instructions.md'"

H2="$(new_home own-files)"
mkdir -p "$H2/.gemini/config"
printf '# My Antigravity rules\n' > "$H2/.gemini/config/AGENTS.md"
printf '{"PreToolUse":[{"matcher":"run_command","hooks":[{"type":"command","command":"echo user"}]}]}\n' > "$H2/.gemini/config/hooks.json"
printf '{"theme":"user-dark","custom":42}\n' > "$H2/.gemini/config/config.json"
cp "$H2/.gemini/config/hooks.json" "$WORK/hooks.before"
cp "$H2/.gemini/config/config.json" "$WORK/config.before"
run_install "$H2" --tools antigravity
check "user AGENTS.md is kept byte for byte and aside copy is written" \
    "[ \"\$(cat '$H2/.gemini/config/AGENTS.md')\" = '# My Antigravity rules' ] && cmp -s '$WORK/agy-english.md' '$H2/.gemini/config/AGENTS.md.claude-config'"
check "user hooks.json and config.json are untouched byte for byte on install" \
    "cmp -s '$WORK/hooks.before' '$H2/.gemini/config/hooks.json' && cmp -s '$WORK/config.before' '$H2/.gemini/config/config.json'"
run_verify "$H2" --tools antigravity
check "verify fails while the shared text is only beside AGENTS.md" \
    "[ '$VRC' = 1 ] && grep -q 'AGENTS.md.claude-config, which Antigravity CLI does not read' '$OUT'"

echo ""
echo "=== Coexistence with Gemini CLI and selective uninstall ==="
H3="$(new_home coexist)"
mkdir -p "$H3/.gemini/config"
printf '{"userHook":true}\n' > "$H3/.gemini/config/hooks.json"
cp "$H3/.gemini/config/hooks.json" "$WORK/coexist-hooks.before"
if run_install "$H3" --tools gemini,antigravity; then pass "--tools gemini,antigravity installs cleanly"; else fail "--tools gemini,antigravity installs cleanly"; sed 's/^/    /' "$OUT"; fi
check "separate manifests and layouts exist without collision" \
    "[ -f '$H3/.gemini/.install-manifest.json' ] && [ -f '$H3/.gemini/config/.install-manifest-agy.json' ] && [ -f '$H3/.gemini/GEMINI.md' ] && [ -f '$H3/.gemini/config/AGENTS.md' ]"
run_verify "$H3" --tools gemini,antigravity
check "verify --tools gemini,antigravity passes" "[ '$VRC' = 0 ]"

if run_install "$H3" --uninstall antigravity; then pass "uninstall antigravity exits 0"; else fail "uninstall antigravity exits 0"; sed 's/^/    /' "$OUT"; fi
check "tracked antigravity files and manifest are removed" \
    "[ ! -e '$H3/.gemini/config/agents' ] && [ ! -e '$H3/.gemini/config/AGENTS.md' ] && [ ! -e '$H3/.gemini/config/.install-manifest-agy.json' ]"
check "user hooks.json, Gemini CLI adapter and ~/.agents stay untouched" \
    "cmp -s '$WORK/coexist-hooks.before' '$H3/.gemini/config/hooks.json' && [ -f '$H3/.gemini/agents/code-reviewer.md' ] && [ -f '$H3/.gemini/settings.json' ] && [ -f '$H3/.gemini/GEMINI.md' ] && [ -f '$H3/.agents/instructions.md' ]"
run_verify "$H3" --tools gemini
check "verify --tools gemini still passes after uninstalling antigravity" "[ '$VRC' = 0 ]"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
