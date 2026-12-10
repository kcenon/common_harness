#!/bin/bash
# gemini-target.sh
# The Gemini CLI adapter of scripts/install.sh, bootstrap.sh and
# scripts/verify.sh (#1124). Sourced, not run. Chosen with --tools
# (or INSTALL_TOOLS) naming gemini, or by detection; the shared tree under
# ~/.agents is installed by shared-instructions.sh, not here.
# install.sh --uninstall gemini removes it again (uninstall_gemini_target).
#
# What it installs, under $GEMINI_HOME (default ~/.gemini):
#   hooks/before-tool.sh    the Gemini BeforeTool entry, from adapters/gemini/hooks/
#   hooks/guards/*.sh       the core guards, from core/guards/
#   hooks/lib/*.sh          the libraries they source, from core/guards/lib/
#   agents/*.md             the agent roles, from adapters/gemini/agents/
#   settings.json           BeforeTool registration and context.fileName
#   GEMINI.md               the shared global instructions, rendered from
#                           core/instructions/global.md.tmpl like
#                           ~/.agents/instructions.md
#   .install-manifest.json  SHA-256 of each file above, for local-edit checks
# Nothing under ~/.claude or .claude is read or written.
#
# settings.json is auto-merged non-destructively when an existing user file is
# a valid JSON object (preserving all existing keys and hooks, adding
# hooks.BeforeTool and context.fileName). If settings.json is not valid JSON,
# it is kept byte-for-byte and settings.json.claude-config is written beside it.
# GEMINI.md is replaced only when it is the unedited file a previous run wrote;
# otherwise GEMINI.md.claude-config is written beside it with merge guidance.

GEMINI_TARGET_ENTRY='before-tool.sh'
# Gemini CLI hook timeout is in milliseconds (default 60000).
GEMINI_TARGET_TIMEOUT_MS=30000
GEMINI_TARGET_SETTINGS_ASIDE='settings.json.claude-config'
GEMINI_TARGET_MD_ASIDE='GEMINI.md.claude-config'

gemini_target_home() {
    printf '%s\n' "${GEMINI_HOME:-$HOME/.gemini}"
}

# gemini_target_settings_json <entry path>: the settings.json this target writes.
gemini_target_settings_json() {
    local entry="$1" quoted
    quoted="'$(printf '%s' "$entry" | sed "s/'/'\\\\''/g")'"
    jq -n --arg cmd "bash $quoted" --argjson t "$GEMINI_TARGET_TIMEOUT_MS" '{
        context: {
            fileName: ["AGENTS.md", "GEMINI.md"]
        },
        hooks: {
            BeforeTool: [
                {
                    matcher: "run_shell_command",
                    hooks: [
                        {
                            name: "common-harness-guards",
                            type: "command",
                            command: $cmd,
                            timeout: $t
                        }
                    ]
                }
            ]
        }
    }'
}

# install_gemini_target <repo dir>
#   Installs the Gemini CLI target. Needs install-manifest.sh sourced and the
#   info/success/warning helpers of the caller. Returns 1 with a reason on
#   stderr when it cannot install.
install_gemini_target() {
    local repo="$1" home hooks entry_src new_json status
    home="$(gemini_target_home)"
    hooks="$home/hooks"
    entry_src="$repo/adapters/gemini/hooks/$GEMINI_TARGET_ENTRY"

    if [ ! -f "$entry_src" ] || [ ! -f "$repo/core/guards/dangerous-command-guard.sh" ]; then
        echo "Gemini target: source missing ($entry_src or core/guards/)" >&2
        return 1
    fi
    if ! command -v jq > /dev/null 2>&1; then
        echo "Gemini target: jq is required by the hook entry and was not found; install jq and run again. Nothing was written." >&2
        return 1
    fi

    local prev_manifest="${MANIFEST_PATH:-}" prev_keys=()
    [ "${#MANIFEST_MANAGED_KEYS[@]}" -eq 0 ] || prev_keys=("${MANIFEST_MANAGED_KEYS[@]}")
    MANIFEST_PATH="$home/.install-manifest.json"
    manifest_reset_managed_keys

    mkdir -p "$hooks/guards" "$hooks/lib" || return 1
    manifest_copy_file "$entry_src" "$hooks/$GEMINI_TARGET_ENTRY" "hooks/$GEMINI_TARGET_ENTRY" 1 || true
    manifest_copy_files "$repo/core/guards" "$hooks/guards" "hooks/guards" "*.sh" 1
    manifest_copy_files "$repo/core/guards/lib" "$hooks/lib" "hooks/lib" "*.sh" 1
    manifest_copy_files "$repo/adapters/gemini/agents" "$home/agents" "agents" "*.md" 0

    new_json="$(manifest_mktemp gemini-settings)" || return 1
    gemini_target_settings_json "$hooks/$GEMINI_TARGET_ENTRY" > "$new_json" || {
        rm -f "$new_json"
        echo "Gemini target: settings.json could not be built" >&2
        return 1
    }
    _gemini_target_place_settings "$new_json" "$home" "$hooks/$GEMINI_TARGET_ENTRY"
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

    success "Gemini guards installed in $hooks (entry, guards/, lib/)"
    success "Gemini agent roles installed in $home/agents"
    case "$status" in
        new) success "Gemini settings.json written: $home/settings.json" ;;
        updated) success "Gemini settings.json updated: $home/settings.json" ;;
        merged) success "Gemini settings.json merged: $home/settings.json (existing keys preserved)" ;;
        current) info "Gemini settings.json already current: $home/settings.json" ;;
        aside)
            warning "Gemini settings.json kept: it is not a valid JSON object."
            warning "  The registration was written to $home/$GEMINI_TARGET_SETTINGS_ASIDE instead."
            echo "  Fix the JSON syntax in $home/settings.json and re-run, or merge"
            echo "  hooks.BeforeTool and context.fileName from $home/$GEMINI_TARGET_SETTINGS_ASIDE."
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

# _gemini_target_merge_settings <existing json> <new json> <entry path>
#   Non-destructively merges hooks.BeforeTool and context.fileName into an
#   existing JSON-object settings.json. Sets GEMINI_TARGET_MERGE_RESULT to
#   current (already registered + context.fileName present), merged (written
#   atomically), or invalid (not a valid JSON object or jq failed).
_gemini_target_merge_settings() {
    local dest="$1" new="$2" entry="$3" dir tmp
    if ! jq -e 'type == "object"' "$dest" > /dev/null 2>&1; then
        GEMINI_TARGET_MERGE_RESULT=invalid
        return 1
    fi
    if jq -e --arg entry "$entry" '
        ([.hooks.BeforeTool[]? | .hooks[]? | select(.type == "command") | .command | strings
          | select(contains($entry))] | length) > 0
        and ((.context.fileName | type) == "array")
        and ((.context.fileName | index("AGENTS.md")) != null)
        and ((.context.fileName | index("GEMINI.md")) != null)
    ' "$dest" > /dev/null 2>&1; then
        GEMINI_TARGET_MERGE_RESULT=current
        return 0
    fi
    dir="$(dirname "$dest")"
    tmp="$(mktemp "$dir/.settings.json.tmp.XXXXXX")" || {
        GEMINI_TARGET_MERGE_RESULT=invalid
        return 1
    }
    if jq --slurpfile gen "$new" --arg entry "$entry" '
        .context = (if (.context | type) == "object" then .context else {} end)
        | .context.fileName = (
            (if (.context.fileName | type) == "array" then .context.fileName
             elif (.context.fileName | type) == "string" then [.context.fileName]
             else [] end)
            | reduce ("AGENTS.md", "GEMINI.md") as $f (.; if index($f) then . else . + [$f] end)
          )
        | .hooks = (if (.hooks | type) == "object" then .hooks else {} end)
        | .hooks.BeforeTool = (if (.hooks.BeforeTool | type) == "array" then .hooks.BeforeTool else [] end)
        | if ([.hooks.BeforeTool[]? | .hooks[]? | select(.type == "command") | .command | strings
               | select(contains($entry))] | length) > 0
          then .
          else .hooks.BeforeTool += $gen[0].hooks.BeforeTool
          end
    ' "$dest" > "$tmp" 2> /dev/null && mv -f "$tmp" "$dest"; then
        GEMINI_TARGET_MERGE_RESULT=merged
        return 0
    fi
    rm -f "$tmp"
    GEMINI_TARGET_MERGE_RESULT=invalid
    return 1
}

# _gemini_target_place_settings <new file> <gemini home> <entry path>
#   Places settings.json: writes when missing/unedited, non-destructively
#   merges when an existing user file is a valid JSON object, and falls back
#   to settings.json.claude-config if the file is not valid JSON.
#   Sets GEMINI_TARGET_PLACED to new, updated, merged, current, or aside.
_gemini_target_place_settings() {
    local new="$1" home="$2" entry="$3" name="settings.json" aside="$GEMINI_TARGET_SETTINGS_ASIDE"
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
    if _gemini_target_merge_settings "$dest" "$new" "$entry"; then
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
    local repo="$1" home hooks src rel
    home="$(gemini_target_home)"
    hooks="$home/hooks"
    GEMINI_VERIFY_OK=0
    GEMINI_VERIFY_DIFF=0
    GEMINI_VERIFY_MISS=0

    info "Gemini target: $home"
    _gemini_verify_file "$repo/adapters/gemini/hooks/$GEMINI_TARGET_ENTRY" "$hooks/$GEMINI_TARGET_ENTRY" "gemini hooks/$GEMINI_TARGET_ENTRY"
    for src in "$repo"/core/guards/*.sh; do
        [ -f "$src" ] || continue
        rel="${src##*/}"
        _gemini_verify_file "$src" "$hooks/guards/$rel" "gemini hooks/guards/$rel"
    done
    for src in "$repo"/core/guards/lib/*.sh; do
        [ -f "$src" ] || continue
        rel="${src##*/}"
        _gemini_verify_file "$src" "$hooks/lib/$rel" "gemini hooks/lib/$rel"
    done
    for src in "$repo"/adapters/gemini/agents/*.md; do
        [ -f "$src" ] || continue
        rel="${src##*/}"
        _gemini_verify_file "$src" "$home/agents/$rel" "gemini agents/$rel"
    done
    _gemini_verify_registration "$home"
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

_gemini_verify_registration() {
    local home="$1" entry label="gemini settings.json (BeforeTool registration)"
    entry="$home/hooks/$GEMINI_TARGET_ENTRY"
    if ! command -v jq > /dev/null 2>&1; then
        error "DIFF: $label -- jq not found, so the registration cannot be read (the entry needs jq too)"
        GEMINI_VERIFY_DIFF=$((GEMINI_VERIFY_DIFF + 1))
        return
    fi
    if [ -f "$home/settings.json" ] && jq -e --arg e "$entry" '
            [.hooks.BeforeTool[]? | .hooks[]? | select(.type == "command") | .command | strings
             | select(contains($e))] | length > 0' "$home/settings.json" > /dev/null 2>&1; then
        success "SYNC: $label"
        GEMINI_VERIFY_OK=$((GEMINI_VERIFY_OK + 1))
    elif [ -f "$home/$GEMINI_TARGET_SETTINGS_ASIDE" ]; then
        error "DIFF: $label -- not registered in settings.json; merge $home/$GEMINI_TARGET_SETTINGS_ASIDE into it (docs/guides/GEMINI.md)"
        GEMINI_VERIFY_DIFF=$((GEMINI_VERIFY_DIFF + 1))
    else
        warning "MISS: $label"
        GEMINI_VERIFY_MISS=$((GEMINI_VERIFY_MISS + 1))
    fi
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
    if [ -f "$home/settings.json" ] && grep -qF "$home/hooks/$GEMINI_TARGET_ENTRY" "$home/settings.json" 2> /dev/null; then
        warning "$home/settings.json still registers $home/hooks/$GEMINI_TARGET_ENTRY; remove that BeforeTool group by hand."
    fi
    info "Left in place: any user-edited $home/settings.json or $home/GEMINI.md, ~/.agents/ and every other tool's files."
    return "$rc"
}
