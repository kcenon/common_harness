#!/bin/bash
# antigravity-target.sh
# The Antigravity CLI (agy) adapter of scripts/install.sh, bootstrap.sh and
# scripts/verify.sh (#1147). Sourced, not run. Chosen with --tools (or
# INSTALL_TOOLS) naming antigravity or agy, or by detection; the shared tree
# under ~/.agents is installed by shared-instructions.sh, not here.
# install.sh --uninstall antigravity removes it again
# (uninstall_antigravity_target).
#
# What it installs, under $ANTIGRAVITY_HOME (default ~/.gemini/config):
#   agents/<name>/agent.md       the agent roles, from adapters/antigravity/agents/
#   AGENTS.md                    the shared global instructions, rendered from
#                                core/instructions/global.md.tmpl like
#                                ~/.agents/instructions.md
#   .install-manifest-agy.json   SHA-256 of each file above, for local-edit checks
# Nothing under ~/.claude, ~/.codex, ~/.gemini/settings.json, or
# ~/.gemini/config/hooks.json is read or written.
#
# AGENTS.md is replaced only when it is the unedited file a previous run wrote;
# otherwise AGENTS.md.claude-config is written beside it with merge guidance.

ANTIGRAVITY_TARGET_MANIFEST='.install-manifest-agy.json'
ANTIGRAVITY_TARGET_MD_ASIDE='AGENTS.md.claude-config'

antigravity_target_home() {
    printf '%s\n' "${ANTIGRAVITY_HOME:-$HOME/.gemini/config}"
}

# _antigravity_target_place <new file> <antigravity home> <name> <aside name>
#   Writes <name> when it is missing or is the unedited file of an earlier
#   run; otherwise writes <aside name> beside it. Sets ANTIGRAVITY_TARGET_PLACED
#   to new, updated, current or aside.
_antigravity_target_place() {
    local new="$1" home="$2" name="$3" aside="$4" dest stored new_sha dest_sha
    dest="$home/$name"
    new_sha="$(_manifest_hash "$new")"
    if [ ! -f "$dest" ]; then
        cp "$new" "$dest" && _manifest_write "$name" "$new_sha"
        manifest_track_key "$name"
        ANTIGRAVITY_TARGET_PLACED=new
        return
    fi
    dest_sha="$(_manifest_hash "$dest")"
    stored="$(_manifest_read "$name")"
    if [ "$dest_sha" = "$new_sha" ]; then
        [ "$stored" = "$new_sha" ] || _manifest_write "$name" "$new_sha"
        manifest_track_key "$name"
        ANTIGRAVITY_TARGET_PLACED=current
        return
    fi
    if [ -n "$stored" ] && [ "$dest_sha" = "$stored" ]; then
        cp "$new" "$dest" && _manifest_write "$name" "$new_sha"
        manifest_track_key "$name"
        ANTIGRAVITY_TARGET_PLACED=updated
        return
    fi
    [ -z "$stored" ] || manifest_track_key "$name"
    cp "$new" "$home/$aside" && _manifest_write "$aside" "$new_sha"
    manifest_track_key "$aside"
    ANTIGRAVITY_TARGET_PLACED=aside
}

# antigravity_target_install_agents_md <repo dir> <antigravity home>
antigravity_target_install_agents_md() {
    local repo="$1" home="$2" tmp size
    # shellcheck disable=SC1091
    . "$repo/scripts/lib/shared-instructions.sh"
    tmp="$(manifest_mktemp antigravity-md)" || return 1
    if ! shared_instructions_render "$repo" global "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    size="$(wc -c < "$tmp" | tr -d ' ')"
    _antigravity_target_place "$tmp" "$home" "AGENTS.md" "$ANTIGRAVITY_TARGET_MD_ASIDE"
    rm -f "$tmp"
    case "$ANTIGRAVITY_TARGET_PLACED" in
        new|updated) chmod 644 "$home/AGENTS.md" ;;
        aside) chmod 644 "$home/$ANTIGRAVITY_TARGET_MD_ASIDE" ;;
    esac
    case "$ANTIGRAVITY_TARGET_PLACED" in
        new|updated) success "Antigravity AGENTS.md written: $home/AGENTS.md (shared instructions, $size bytes)" ;;
        current) info "Antigravity AGENTS.md already current: $home/AGENTS.md" ;;
        aside)
            warning "Antigravity AGENTS.md kept: it was not written by this installer, or it was edited since."
            warning "  The shared instructions were written to $home/$ANTIGRAVITY_TARGET_MD_ASIDE instead."
            echo "  Antigravity CLI reads AGENTS.md: copy the parts you want from that file into it."
            ;;
    esac
    return 0
}

# install_antigravity_target <repo dir>
#   Installs the Antigravity CLI target. Needs install-manifest.sh sourced
#   and the info/success/warning helpers of the caller. Returns 1 with a
#   reason on stderr when it cannot install.
install_antigravity_target() {
    local repo="$1" home
    home="$(antigravity_target_home)"

    if [ ! -d "$repo/adapters/antigravity/agents" ]; then
        echo "Antigravity target: source missing ($repo/adapters/antigravity/agents)" >&2
        return 1
    fi

    local prev_manifest="${MANIFEST_PATH:-}" prev_keys=()
    [ "${#MANIFEST_MANAGED_KEYS[@]}" -eq 0 ] || prev_keys=("${MANIFEST_MANAGED_KEYS[@]}")
    MANIFEST_PATH="$home/$ANTIGRAVITY_TARGET_MANIFEST"
    manifest_reset_managed_keys

    mkdir -p "$home" || return 1
    manifest_copy_tree "$repo/adapters/antigravity/agents" "$home/agents" "agents" 0

    antigravity_target_install_agents_md "$repo" "$home" || {
        MANIFEST_PATH="$prev_manifest"
        MANIFEST_MANAGED_KEYS=()
        [ "${#prev_keys[@]}" -eq 0 ] || MANIFEST_MANAGED_KEYS=("${prev_keys[@]}")
        return 1
    }

    manifest_prune_tracked "$home"
    MANIFEST_PATH="$prev_manifest"
    MANIFEST_MANAGED_KEYS=()
    [ "${#prev_keys[@]}" -eq 0 ] || MANIFEST_MANAGED_KEYS=("${prev_keys[@]}")

    success "Antigravity agent roles installed in $home/agents"
    return 0
}

_antigravity_verify_file() {
    local src="$1" dst="$2" label="$3"
    if [ ! -f "$dst" ]; then
        warning "MISS: $label"
        ANTIGRAVITY_VERIFY_MISS=$((ANTIGRAVITY_VERIFY_MISS + 1))
    elif cmp -s <(tr -d '\r' < "$src") <(tr -d '\r' < "$dst"); then
        success "SYNC: $label"
        ANTIGRAVITY_VERIFY_OK=$((ANTIGRAVITY_VERIFY_OK + 1))
    else
        error "DIFF: $label"
        ANTIGRAVITY_VERIFY_DIFF=$((ANTIGRAVITY_VERIFY_DIFF + 1))
    fi
}

_antigravity_verify_agents_md() {
    local repo="$1" home="$2" label="antigravity AGENTS.md (shared instructions)" tmp policy
    if [ ! -f "$home/AGENTS.md" ]; then
        warning "MISS: $label"
        ANTIGRAVITY_VERIFY_MISS=$((ANTIGRAVITY_VERIFY_MISS + 1))
        return
    fi
    # shellcheck disable=SC1091
    . "$repo/scripts/lib/shared-instructions.sh"
    tmp="$(mktemp "${TMPDIR:-/tmp}/antigravity-verify.XXXXXX")" || {
        error "DIFF: $label -- could not render the shared instructions"
        ANTIGRAVITY_VERIFY_DIFF=$((ANTIGRAVITY_VERIFY_DIFF + 1))
        return
    }
    while IFS= read -r policy; do
        CONTENT_LANGUAGE="$policy" shared_instructions_render "$repo" global "$tmp" 2> /dev/null || continue
        if cmp -s <(tr -d '\r' < "$tmp") <(tr -d '\r' < "$home/AGENTS.md"); then
            rm -f "$tmp"
            success "SYNC: $label (rendered: $policy)"
            ANTIGRAVITY_VERIFY_OK=$((ANTIGRAVITY_VERIFY_OK + 1))
            return
        fi
    done < <(all_policy_values)
    rm -f "$tmp"
    if [ -f "$home/$ANTIGRAVITY_TARGET_MD_ASIDE" ]; then
        error "DIFF: $label -- AGENTS.md is not the shared text; it is in $home/$ANTIGRAVITY_TARGET_MD_ASIDE, which Antigravity CLI does not read"
    else
        error "DIFF: $label"
    fi
    ANTIGRAVITY_VERIFY_DIFF=$((ANTIGRAVITY_VERIFY_DIFF + 1))
}

# verify_antigravity_target <repo dir>
#   Compares the installed Antigravity target with the repository. Sets
#   ANTIGRAVITY_VERIFY_OK, ANTIGRAVITY_VERIFY_DIFF and ANTIGRAVITY_VERIFY_MISS.
verify_antigravity_target() {
    local repo="$1" home src dir role rel
    home="$(antigravity_target_home)"
    ANTIGRAVITY_VERIFY_OK=0
    ANTIGRAVITY_VERIFY_DIFF=0
    ANTIGRAVITY_VERIFY_MISS=0

    info "Antigravity target: $home"
    for src in "$repo"/adapters/antigravity/agents/*/agent.md; do
        [ -f "$src" ] || continue
        dir="${src%/agent.md}"
        role="${dir##*/}"
        rel="$role/agent.md"
        _antigravity_verify_file "$src" "$home/agents/$rel" "antigravity agents/$rel"
    done
    _antigravity_verify_agents_md "$repo" "$home"
}

# uninstall_antigravity_target
uninstall_antigravity_target() {
    local home prev_manifest="${MANIFEST_PATH:-}" rc=0
    home="$(antigravity_target_home)"
    if [ ! -f "$home/$ANTIGRAVITY_TARGET_MANIFEST" ]; then
        info "Antigravity CLI: no install manifest in $home, so nothing of this installer is there to remove."
        return 0
    fi
    info "Removing the Antigravity CLI adapter from $home"
    MANIFEST_PATH="$home/$ANTIGRAVITY_TARGET_MANIFEST"
    manifest_remove_tracked "$home" || rc=1
    MANIFEST_PATH="$prev_manifest"
    info "Left in place: any user-edited $home/AGENTS.md, hooks.json, config.json, ~/.agents/ and every other tool's files."
    return "$rc"
}
