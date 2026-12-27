#!/bin/bash
# gemini-target.sh
# The Gemini CLI adapter of scripts/install.sh, bootstrap.sh and
# scripts/verify.sh (#1124). Sourced, not run. Chosen with --tools
# (or INSTALL_TOOLS) naming gemini, or by detection; the shared tree under
# ~/.agents is installed by shared-instructions.sh, not here.
# install.sh --uninstall gemini removes it again (uninstall_gemini_target).
#
# What it installs, under $GEMINI_HOME (default ~/.gemini):
#   agents/*.md             the agent roles, from adapters/gemini/agents/
#   settings.json           context.fileName configuration
#   GEMINI.md               the shared global instructions, rendered from
#                           core/instructions/global.md.tmpl like
#                           ~/.agents/instructions.md
#   .install-manifest.json  SHA-256 of each file above, for local-edit checks
# Nothing under ~/.claude or .claude is read or written.
#
# settings.json is auto-merged non-destructively when an existing user file is
# a valid JSON object (preserving all existing keys and hooks, ensuring
# context.fileName includes AGENTS.md and GEMINI.md, and stripping any legacy
# common-harness-guards BeforeTool entry left by an earlier install). If
# settings.json is not valid JSON, it is kept byte-for-byte and
# settings.json.claude-config is written beside it.
# GEMINI.md is replaced only when it is the unedited file a previous run wrote;
# otherwise GEMINI.md.claude-config is written beside it with merge guidance.

GEMINI_TARGET_SETTINGS_ASIDE='settings.json.claude-config'
GEMINI_TARGET_MD_ASIDE='GEMINI.md.claude-config'

gemini_target_home() {
    printf '%s\n' "${GEMINI_HOME:-$HOME/.gemini}"
}

_gemini_json_tool() {
    if [ -n "${_manifest_json_tool:-}" ] && command -v "$_manifest_json_tool" > /dev/null 2>&1; then
        printf '%s\n' "$_manifest_json_tool"
    elif command -v python3 > /dev/null 2>&1; then
        printf 'python3\n'
    elif command -v python > /dev/null 2>&1; then
        printf 'python\n'
    fi
}

# gemini_target_settings_json: the settings.json this target writes.
gemini_target_settings_json() {
    cat <<'JSON'
{
  "context": {
    "fileName": [
      "AGENTS.md",
      "GEMINI.md"
    ]
  }
}
JSON
}

# install_gemini_target <repo dir>
#   Installs the Gemini CLI target. Needs install-manifest.sh sourced and the
#   info/success/warning helpers of the caller. Returns 1 with a reason on
#   stderr when it cannot install.
install_gemini_target() {
    local repo="$1" home new_json status
    home="$(gemini_target_home)"

    if [ ! -d "$repo/adapters/gemini/agents" ]; then
        echo "Gemini target: source missing ($repo/adapters/gemini/agents)" >&2
        return 1
    fi

    local prev_manifest="${MANIFEST_PATH:-}" prev_keys=()
    [ "${#MANIFEST_MANAGED_KEYS[@]}" -eq 0 ] || prev_keys=("${MANIFEST_MANAGED_KEYS[@]}")
    MANIFEST_PATH="$home/.install-manifest.json"
    manifest_reset_managed_keys

    mkdir -p "$home" || return 1
    manifest_copy_files "$repo/adapters/gemini/agents" "$home/agents" "agents" "*.md" 0

    new_json="$(manifest_mktemp gemini-settings)" || return 1
    gemini_target_settings_json > "$new_json" || {
        rm -f "$new_json"
        echo "Gemini target: settings.json could not be built" >&2
        return 1
    }
    _gemini_target_place_settings "$new_json" "$home"
    status="$GEMINI_TARGET_PLACED"
    rm -f "$new_json"
    case "$status" in
        new|updated|merged) chmod 644 "$home/settings.json" ;;
        aside) chmod 644 "$home/$GEMINI_TARGET_SETTINGS_ASIDE" ;;
    esac

    gemini_target_install_gemini_md "$repo" "$home" || {
        MANIFEST_PATH="$prev_manifest"
        MANIFEST_MANAGED_KEYS=()
        [ "${#prev_keys[@]}" -eq 0 ] || MANIFEST_MANAGED_KEYS=("${prev_keys[@]}")
        return 1
    }

    manifest_prune_tracked "$home"
    MANIFEST_PATH="$prev_manifest"
    MANIFEST_MANAGED_KEYS=()
    [ "${#prev_keys[@]}" -eq 0 ] || MANIFEST_MANAGED_KEYS=("${prev_keys[@]}")

    success "Gemini agent roles installed in $home/agents"
    case "$status" in
        new) success "Gemini settings.json written: $home/settings.json" ;;
        updated) success "Gemini settings.json updated: $home/settings.json" ;;
        merged) success "Gemini settings.json merged: $home/settings.json (existing keys preserved)" ;;
        current) info "Gemini settings.json already current: $home/settings.json" ;;
        aside)
            warning "Gemini settings.json kept: it is not a valid JSON object."
            warning "  The configuration was written to $home/$GEMINI_TARGET_SETTINGS_ASIDE instead."
            echo "  Fix the JSON syntax in $home/settings.json and re-run, or merge"
            echo "  context.fileName from $home/$GEMINI_TARGET_SETTINGS_ASIDE."
            ;;
    esac
    return 0
}

# _gemini_target_place <new file> <gemini home> <name> <aside name>
#   Writes <name> when it is missing or is the unedited file of an earlier
#   run; otherwise writes <aside name> beside it. Sets GEMINI_TARGET_PLACED to
#   new, updated, current or aside.
_gemini_target_place() {
    local new="$1" home="$2" name="$3" aside="$4" dest stored new_sha dest_sha
    dest="$home/$name"
    new_sha="$(_manifest_hash "$new")"
    if [ ! -f "$dest" ]; then
        cp "$new" "$dest" && _manifest_write "$name" "$new_sha"
        manifest_track_key "$name"
        GEMINI_TARGET_PLACED=new
        return
    fi
    dest_sha="$(_manifest_hash "$dest")"
    stored="$(_manifest_read "$name")"
    if [ "$dest_sha" = "$new_sha" ]; then
        [ "$stored" = "$new_sha" ] || _manifest_write "$name" "$new_sha"
        manifest_track_key "$name"
        GEMINI_TARGET_PLACED=current
        return
    fi
    if [ -n "$stored" ] && [ "$dest_sha" = "$stored" ]; then
        cp "$new" "$dest" && _manifest_write "$name" "$new_sha"
        manifest_track_key "$name"
        GEMINI_TARGET_PLACED=updated
        return
    fi
    [ -z "$stored" ] || manifest_track_key "$name"
    cp "$new" "$home/$aside" && _manifest_write "$aside" "$new_sha"
    manifest_track_key "$aside"
    GEMINI_TARGET_PLACED=aside
}

# _gemini_target_merge_settings <existing json>
#   Non-destructively merges context.fileName into an existing JSON-object
#   settings.json and removes any legacy common-harness-guards BeforeTool entry.
#   Sets GEMINI_TARGET_MERGE_RESULT to current, merged, or invalid.
_gemini_target_merge_settings() {
    local dest="$1" dir tmp py rc=0
    py="$(_gemini_json_tool)"
    if [ -z "$py" ]; then
        GEMINI_TARGET_MERGE_RESULT=invalid
        return 1
    fi
    dir="$(dirname "$dest")"
    tmp="$(mktemp "$dir/.settings.json.tmp.XXXXXX")" || {
        GEMINI_TARGET_MERGE_RESULT=invalid
        return 1
    }
    "$py" - "$dest" "$tmp" <<'PY' || rc=$?
import json, sys

dest, tmp = sys.argv[1], sys.argv[2]
try:
    with open(dest, encoding="utf-8") as fh:
        doc = json.load(fh)
except Exception:
    sys.exit(2)
if not isinstance(doc, dict):
    sys.exit(2)

def is_legacy_hook(entry):
    if not isinstance(entry, dict):
        return False
    if entry.get("name") == "common-harness-guards":
        return True
    cmd = entry.get("command")
    return isinstance(cmd, str) and ("before-tool.sh" in cmd or "before-tool.ps1" in cmd)

changed = False
ctx = doc.get("context")
if not isinstance(ctx, dict):
    ctx = {}
    doc["context"] = ctx
    changed = True

fn = ctx.get("fileName")
if isinstance(fn, list):
    files = list(fn)
elif isinstance(fn, str):
    files = [fn]
    changed = True
else:
    files = []
    changed = True

for req in ("AGENTS.md", "GEMINI.md"):
    if req not in files:
        files.append(req)
        changed = True
if ctx.get("fileName") != files:
    ctx["fileName"] = files
    changed = True

hooks = doc.get("hooks")
if isinstance(hooks, dict) and isinstance(hooks.get("BeforeTool"), list):
    new_bt = []
    bt_changed = False
    for group in hooks["BeforeTool"]:
        if isinstance(group, dict) and isinstance(group.get("hooks"), list):
            kept = [h for h in group["hooks"] if not is_legacy_hook(h)]
            if len(kept) != len(group["hooks"]):
                bt_changed = True
                if kept:
                    ng = dict(group)
                    ng["hooks"] = kept
                    new_bt.append(ng)
            else:
                new_bt.append(group)
        else:
            new_bt.append(group)
    if bt_changed:
        changed = True
        if new_bt:
            hooks["BeforeTool"] = new_bt
        else:
            del hooks["BeforeTool"]
        if not hooks:
            del doc["hooks"]

if not changed:
    sys.exit(10)

with open(tmp, "w", encoding="utf-8") as fh:
    json.dump(doc, fh, indent=2)
    fh.write("\n")
PY
    if [ "$rc" -eq 10 ]; then
        rm -f "$tmp"
        GEMINI_TARGET_MERGE_RESULT=current
        return 0
    fi
    if [ "$rc" -eq 0 ] && mv -f "$tmp" "$dest"; then
        GEMINI_TARGET_MERGE_RESULT=merged
        return 0
    fi
    rm -f "$tmp"
    GEMINI_TARGET_MERGE_RESULT=invalid
    return 1
}

# _gemini_target_place_settings <new file> <gemini home>
#   Places settings.json: writes when missing/unedited, non-destructively
#   merges when an existing user file is a valid JSON object, and falls back
#   to settings.json.claude-config if the file is not valid JSON.
#   Sets GEMINI_TARGET_PLACED to new, updated, merged, current, or aside.
_gemini_target_place_settings() {
    local new="$1" home="$2" name="settings.json" aside="$GEMINI_TARGET_SETTINGS_ASIDE"
    local dest stored new_sha dest_sha
    dest="$home/$name"
    new_sha="$(_manifest_hash "$new")"
    if [ ! -f "$dest" ]; then
        cp "$new" "$dest" && _manifest_write "$name" "$new_sha"
        manifest_track_key "$name"
        GEMINI_TARGET_PLACED=new
        return
    fi
    dest_sha="$(_manifest_hash "$dest")"
    stored="$(_manifest_read "$name")"
    if [ "$dest_sha" = "$new_sha" ]; then
        [ "$stored" = "$new_sha" ] || _manifest_write "$name" "$new_sha"
        manifest_track_key "$name"
        GEMINI_TARGET_PLACED=current
        return
    fi
    if [ -n "$stored" ] && [ "$dest_sha" = "$stored" ]; then
        cp "$new" "$dest" && _manifest_write "$name" "$new_sha"
        manifest_track_key "$name"
        GEMINI_TARGET_PLACED=updated
        return
    fi
    # User-created or user-edited settings.json: try non-destructive auto-merge.
    # Keep existing manifest tracking unchanged so uninstall never deletes a
    # user-owned or user-edited settings.json.
    [ -z "$stored" ] || manifest_track_key "$name"
    if _gemini_target_merge_settings "$dest"; then
        rm -f "$home/$aside"
        GEMINI_TARGET_PLACED="$GEMINI_TARGET_MERGE_RESULT"
        return
    fi
    cp "$new" "$home/$aside" && _manifest_write "$aside" "$new_sha"
    manifest_track_key "$aside"
    GEMINI_TARGET_PLACED=aside
}

# gemini_target_install_gemini_md <repo dir> <gemini home>
gemini_target_install_gemini_md() {
    local repo="$1" home="$2" tmp size
    # shellcheck disable=SC1091
    . "$repo/scripts/lib/shared-instructions.sh"
    tmp="$(manifest_mktemp gemini-md)" || return 1
    if ! shared_instructions_render "$repo" global "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    size="$(wc -c < "$tmp" | tr -d ' ')"
    _gemini_target_place "$tmp" "$home" "GEMINI.md" "$GEMINI_TARGET_MD_ASIDE"
    rm -f "$tmp"
    case "$GEMINI_TARGET_PLACED" in
        new|updated) chmod 644 "$home/GEMINI.md" ;;
        aside) chmod 644 "$home/$GEMINI_TARGET_MD_ASIDE" ;;
    esac
    case "$GEMINI_TARGET_PLACED" in
        new|updated) success "Gemini GEMINI.md written: $home/GEMINI.md (shared instructions, $size bytes)" ;;
        current) info "Gemini GEMINI.md already current: $home/GEMINI.md" ;;
        aside)
            warning "Gemini GEMINI.md kept: it was not written by this installer, or it was edited since."
            warning "  The shared instructions were written to $home/$GEMINI_TARGET_MD_ASIDE instead."
            echo "  Gemini CLI reads GEMINI.md: copy the parts you want from that file into it."
            ;;
    esac
    return 0
}

# verify_gemini_target <repo dir>
#   Compares the installed Gemini target with the repository. Sets
#   GEMINI_VERIFY_OK, GEMINI_VERIFY_DIFF and GEMINI_VERIFY_MISS.
verify_gemini_target() {
    local repo="$1" home src rel
    home="$(gemini_target_home)"
    GEMINI_VERIFY_OK=0
    GEMINI_VERIFY_DIFF=0
    GEMINI_VERIFY_MISS=0

    info "Gemini target: $home"
    for src in "$repo"/adapters/gemini/agents/*.md; do
        [ -f "$src" ] || continue
        rel="${src##*/}"
        _gemini_verify_file "$src" "$home/agents/$rel" "gemini agents/$rel"
    done
    _gemini_verify_settings "$home"
    _gemini_verify_gemini_md "$repo" "$home"
}

_gemini_verify_file() {
    local src="$1" dst="$2" label="$3"
    if [ ! -f "$dst" ]; then
        warning "MISS: $label"
        GEMINI_VERIFY_MISS=$((GEMINI_VERIFY_MISS + 1))
    elif cmp -s <(tr -d '\r' < "$src") <(tr -d '\r' < "$dst"); then
        success "SYNC: $label"
        GEMINI_VERIFY_OK=$((GEMINI_VERIFY_OK + 1))
    else
        error "DIFF: $label"
        GEMINI_VERIFY_DIFF=$((GEMINI_VERIFY_DIFF + 1))
    fi
}

_gemini_verify_settings() {
    local home="$1" label="gemini settings.json (context.fileName)" py rc=0
    if [ ! -f "$home/settings.json" ]; then
        if [ -f "$home/$GEMINI_TARGET_SETTINGS_ASIDE" ]; then
            error "DIFF: $label -- configuration is in $home/$GEMINI_TARGET_SETTINGS_ASIDE, not settings.json"
            GEMINI_VERIFY_DIFF=$((GEMINI_VERIFY_DIFF + 1))
        else
            warning "MISS: $label"
            GEMINI_VERIFY_MISS=$((GEMINI_VERIFY_MISS + 1))
        fi
        return
    fi
    py="$(_gemini_json_tool)"
    if [ -z "$py" ]; then
        error "DIFF: $label -- python3 not found, so settings.json cannot be read"
        GEMINI_VERIFY_DIFF=$((GEMINI_VERIFY_DIFF + 1))
        return
    fi
    "$py" - "$home/settings.json" <<'PY' || rc=$?
import json, sys

try:
    with open(sys.argv[1], encoding="utf-8") as fh:
        doc = json.load(fh)
except Exception:
    sys.exit(2)
if not isinstance(doc, dict):
    sys.exit(2)

fn = doc.get("context", {}).get("fileName") if isinstance(doc.get("context"), dict) else None
has_context = isinstance(fn, list) and "AGENTS.md" in fn and "GEMINI.md" in fn

has_legacy = False
hooks = doc.get("hooks")
if isinstance(hooks, dict) and isinstance(hooks.get("BeforeTool"), list):
    for g in hooks["BeforeTool"]:
        if isinstance(g, dict) and isinstance(g.get("hooks"), list):
            for h in g["hooks"]:
                if isinstance(h, dict):
                    cmd = h.get("command")
                    if h.get("name") == "common-harness-guards" or (isinstance(cmd, str) and ("before-tool.sh" in cmd or "before-tool.ps1" in cmd)):
                        has_legacy = True

if has_legacy:
    sys.exit(3)
if not has_context:
    sys.exit(4)
PY
    case "$rc" in
        0)
            success "SYNC: $label"
            GEMINI_VERIFY_OK=$((GEMINI_VERIFY_OK + 1))
            ;;
        3)
            error "DIFF: $label -- settings.json still registers removed before-tool hook; re-run install to clean it up"
            GEMINI_VERIFY_DIFF=$((GEMINI_VERIFY_DIFF + 1))
            ;;
        *)
            if [ -f "$home/$GEMINI_TARGET_SETTINGS_ASIDE" ]; then
                error "DIFF: $label -- not configured in settings.json; merge $home/$GEMINI_TARGET_SETTINGS_ASIDE into it (docs/guides/GEMINI.md)"
            else
                error "DIFF: $label -- missing context.fileName (AGENTS.md, GEMINI.md)"
            fi
            GEMINI_VERIFY_DIFF=$((GEMINI_VERIFY_DIFF + 1))
            ;;
    esac
}

_gemini_verify_gemini_md() {
    local repo="$1" home="$2" label="gemini GEMINI.md (shared instructions)" tmp policy
    if [ ! -f "$home/GEMINI.md" ]; then
        warning "MISS: $label"
        GEMINI_VERIFY_MISS=$((GEMINI_VERIFY_MISS + 1))
        return
    fi
    # shellcheck disable=SC1091
    . "$repo/scripts/lib/shared-instructions.sh"
    tmp="$(mktemp "${TMPDIR:-/tmp}/gemini-verify.XXXXXX")" || {
        error "DIFF: $label -- could not render the shared instructions"
        GEMINI_VERIFY_DIFF=$((GEMINI_VERIFY_DIFF + 1))
        return
    }
    while IFS= read -r policy; do
        CONTENT_LANGUAGE="$policy" shared_instructions_render "$repo" global "$tmp" 2> /dev/null || continue
        if cmp -s <(tr -d '\r' < "$tmp") <(tr -d '\r' < "$home/GEMINI.md"); then
            rm -f "$tmp"
            success "SYNC: $label (rendered: $policy)"
            GEMINI_VERIFY_OK=$((GEMINI_VERIFY_OK + 1))
            return
        fi
    done < <(all_policy_values)
    rm -f "$tmp"
    if [ -f "$home/$GEMINI_TARGET_MD_ASIDE" ]; then
        error "DIFF: $label -- GEMINI.md is not the shared text; it is in $home/$GEMINI_TARGET_MD_ASIDE, which Gemini CLI does not read"
    else
        error "DIFF: $label"
    fi
    GEMINI_VERIFY_DIFF=$((GEMINI_VERIFY_DIFF + 1))
}

# uninstall_gemini_target
uninstall_gemini_target() {
    local home prev_manifest="${MANIFEST_PATH:-}" rc=0
    home="$(gemini_target_home)"
    if [ ! -f "$home/.install-manifest.json" ]; then
        info "Gemini CLI: no install manifest in $home, so nothing of this installer is there to remove."
        return 0
    fi
    info "Removing the Gemini CLI adapter from $home"
    MANIFEST_PATH="$home/.install-manifest.json"
    manifest_remove_tracked "$home" || rc=1
    MANIFEST_PATH="$prev_manifest"
    if [ -f "$home/settings.json" ] && grep -qE 'before-tool\.(sh|ps1)|common-harness-guards' "$home/settings.json" 2> /dev/null; then
        warning "$home/settings.json still references removed before-tool hook; remove that BeforeTool group by hand."
    fi
    info "Left in place: any user-edited $home/settings.json or $home/GEMINI.md, ~/.agents/ and every other tool's files."
    return "$rc"
}
