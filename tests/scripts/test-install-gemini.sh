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
            case "$n" in claude | codex | gemini | agy) continue ;; esac
            [ -x "$f" ] && [ ! -e "$dir/$n" ] && ln -s "$f" "$dir/$n"
        done
    done
}
mirror_path "$WORK/sys"

run_install() {
    local h="$1"
    shift
    env -u ANTIGRAVITY_HOME -u GEMINI_HOME -u CODEX_HOME -u INSTALL_TOOLS HOME="$h" USERPROFILE="$h" PATH="$WORK/bin:$WORK/sys" \
        AGENT_LANGUAGE=english CONTENT_LANGUAGE=english INSTALL_NPM=n CREATE_LOCAL=n \
        bash "$REPO_ROOT/scripts/install.sh" "$@" < /dev/null > "$OUT" 2>&1
}

run_verify() {
    local h="$1"
    shift
    VRC=0
    env -u ANTIGRAVITY_HOME -u GEMINI_HOME -u CODEX_HOME HOME="$h" PATH="$WORK/bin:$WORK/sys" bash "$REPO_ROOT/scripts/verify.sh" "$@" > "$OUT" 2>&1 || VRC=$?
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
check "agents, settings.json and GEMINI.md are installed without hooks" \
    "[ -f '$H/.gemini/agents/code-reviewer.md' ] && [ -f '$H/.gemini/GEMINI.md' ] && [ ! -e '$H/.gemini/hooks' ]"
check "settings.json configures context.fileName without hooks" \
    "jq -e '(.context.fileName | index(\"AGENTS.md\") != null and index(\"GEMINI.md\") != null) and (.hooks | not)' '$H/.gemini/settings.json' > /dev/null"

run_verify "$H" --tools gemini
check "verify --tools gemini passes a fresh install" "[ '$VRC' = 0 ]"

printf '\n# local edit\n' >> "$H/.gemini/agents/code-reviewer.md"
run_verify "$H" --tools gemini
check "verify fails on a changed agent role and names it" "[ '$VRC' = 1 ] && grep -q 'DIFF: gemini agents/code-reviewer.md' '$OUT'"
cp "$REPO_ROOT/adapters/gemini/agents/code-reviewer.md" "$H/.gemini/agents/code-reviewer.md"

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
    "jq -e '.theme == \"dark\" and (.context.fileName | index(\"AGENTS.md\") != null and index(\"GEMINI.md\") != null) and (.hooks | not)' '$H2/.gemini/settings.json' > /dev/null && [ ! -e '$H2/.gemini/settings.json.claude-config' ]"
check "user GEMINI.md is kept byte for byte" \
    "[ \"\$(cat '$H2/.gemini/GEMINI.md')\" = '# My Gemini rules' ] && [ -f '$H2/.gemini/GEMINI.md.claude-config' ]"
run_install "$H2" --tools gemini
check "re-running install on merged settings.json is idempotent" \
    "jq -e '(.context.fileName | length == 2) and (.hooks | not)' '$H2/.gemini/settings.json' > /dev/null && grep -q 'Gemini settings.json already current' '$OUT'"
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
echo "=== legacy hook migration ==="
H4="$(new_home legacy-migrate)"
run_install "$H4" --tools gemini
mkdir -p "$H4/.gemini/hooks/guards" "$H4/.gemini/hooks/lib"
printf '#!/bin/sh\nexit 0\n' > "$H4/.gemini/hooks/before-tool.sh"
printf 'exit 0\n' > "$H4/.gemini/hooks/before-tool.ps1"
printf '#!/bin/sh\nexit 0\n' > "$H4/.gemini/hooks/guards/dangerous-command-guard.sh"
printf 'exit 0\n' > "$H4/.gemini/hooks/guards/dangerous-command-guard.ps1"
printf '#!/bin/sh\n' > "$H4/.gemini/hooks/lib/tokenize-shell.sh"
cat > "$H4/.gemini/settings.json" << 'JSON'
{
  "theme": "dark",
  "hooks": {
    "BeforeTool": [
      {
        "matcher": "run_shell_command",
        "hooks": [
          {"name": "my-custom-hook", "type": "command", "command": "echo hi"},
          {"name": "common-harness-guards", "type": "command", "command": "before-tool.sh"}
        ]
      }
    ]
  }
}
JSON
python3 - "$H4/.gemini" << 'PY'
import hashlib, json, pathlib, sys
root = pathlib.Path(sys.argv[1])
manifest_path = root / ".install-manifest.json"
m = json.load(manifest_path.open())
for rel in (
    "hooks/before-tool.sh",
    "hooks/before-tool.ps1",
    "hooks/guards/dangerous-command-guard.sh",
    "hooks/guards/dangerous-command-guard.ps1",
    "hooks/lib/tokenize-shell.sh",
):
    m["files"][rel] = hashlib.sha256((root / rel).read_bytes()).hexdigest()
json.dump(m, manifest_path.open("w"), indent=2, sort_keys=True)
PY
run_install "$H4" --tools gemini
check "reinstall prunes legacy hooks, removes common-harness-guards, and preserves custom settings" \
    "[ ! -e '$H4/.gemini/hooks/before-tool.sh' ] && [ ! -e '$H4/.gemini/hooks/before-tool.ps1' ] && [ ! -e '$H4/.gemini/hooks/guards/dangerous-command-guard.sh' ] && [ ! -e '$H4/.gemini/hooks/guards/dangerous-command-guard.ps1' ] && [ ! -e '$H4/.gemini/hooks/lib/tokenize-shell.sh' ] && jq -e '.theme == \"dark\" and (.context.fileName | index(\"AGENTS.md\") != null and index(\"GEMINI.md\") != null) and ([.hooks.BeforeTool[].hooks[].name] == [\"my-custom-hook\"])' '$H4/.gemini/settings.json' > /dev/null"
run_verify "$H4" --tools gemini
check "verify --tools gemini passes after legacy migration" "[ '$VRC' = 0 ]"

H5="$(new_home legacy-uncleaned)"
run_install "$H5" --tools gemini
jq '.hooks.BeforeTool = [{"matcher":"run_shell_command","hooks":[{"name":"common-harness-guards","type":"command","command":"before-tool.sh"}]}]' \
    "$H5/.gemini/settings.json" > "$WORK/legacy-settings.json" && mv "$WORK/legacy-settings.json" "$H5/.gemini/settings.json"
run_verify "$H5" --tools gemini
check "verify fails when settings.json still registers removed before-tool hook" \
    "[ '$VRC' = 1 ] && grep -q 'still registers removed before-tool hook' '$OUT'"

echo ""
echo "=== uninstall gemini ==="
H3="$(new_home uninstall)"
run_install "$H3" --tools gemini
printf 'keep me\n' > "$H3/.gemini/oauth_creds.json"
if run_install "$H3" --uninstall gemini; then pass "uninstall gemini exits 0"; else fail "uninstall gemini exits 0"; sed 's/^/    /' "$OUT"; fi
check "tracked gemini files are removed" \
    "[ ! -e '$H3/.gemini/agents/code-reviewer.md' ] && [ ! -e '$H3/.gemini/settings.json' ] && [ ! -e '$H3/.gemini/GEMINI.md' ] && [ ! -e '$H3/.gemini/.install-manifest.json' ]"
check "user files in ~/.gemini and ~/.agents stay" \
    "[ \"\$(cat '$H3/.gemini/oauth_creds.json')\" = 'keep me' ] && [ -f '$H3/.agents/instructions.md' ]"

echo ""
echo "=== Results: $PASS passed, $FAIL failed ==="
[ "$FAIL" -eq 0 ]
