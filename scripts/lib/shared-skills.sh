#!/bin/bash
# shared-skills.sh
# The skills every coding agent can use (#1080). Sourced by
# scripts/lib/shared-instructions.sh, which installs them with the rest of the
# shared tree.
#
#   core/skills/<name>/  ->  ~/.agents/skills/<name>/           global skills
#   core/skills/<name>/  ->  <project>/.agents/skills/<name>/   project skills
#
# Codex reads both places directly (X1 in docs/design/tool-neutral-layout.md).
# Claude Code does not read .agents/skills (check 7), so it keeps its own
# copies with the same bytes: global/skills/_internal/<name>/ and
# project/.claude/skills/<name>/, written by tools/gen_skills.py and installed
# by the installers as before. Where gen_skills.py puts the Claude Code copy
# of a shared skill is its scope: a skill with a copy under
# project/.claude/skills/ is a project skill, one with a copy under
# global/skills/_internal/ a global skill.
#
# Needs install-manifest.sh sourced, MANIFEST_PATH set by the caller, and the
# caller's success.

# shared_skill_names <repo> <global|project>
#   Prints the names of the shared skills of the scope, one per line.
#   Project skills are listed in core/skills/project-skills.txt; every other
#   skill under core/skills/ is a global skill.
shared_skill_names() {
    local repo="$1" scope="$2" list_file dir name in_project
    case "$scope" in
        global|project) ;;
        *) echo "shared skills: unknown scope '$scope'" >&2; return 1 ;;
    esac
    [ -d "$repo/core/skills" ] || return 0
    list_file="$repo/core/project-skills.txt"
    for dir in "$repo/core/skills"/*/; do
        [ -f "${dir}SKILL.md" ] || continue
        name="$(basename "$dir")"
        in_project=0
        if [ -f "$list_file" ] && grep -Fxq "$name" "$list_file"; then
            in_project=1
        fi
        if [ "$scope" = "project" ] && [ "$in_project" -eq 1 ]; then
            printf '%s\n' "$name"
        elif [ "$scope" = "global" ] && [ "$in_project" -eq 0 ]; then
            printf '%s\n' "$name"
        fi
    done
    return 0
}

# _stage_one_claude_skill <repo> <name> <target_dir>
#   Copies core/skills/<name>/ (excluding agents/openai.yaml) into <target_dir>
#   and overlays adapters/claude/skills/<name>/ when present.
_stage_one_claude_skill() {
    local repo="$1" name="$2" target="$3"
    mkdir -p "$target"
    cp -R "$repo/core/skills/$name"/. "$target/"
    rm -f "$target/agents/openai.yaml"
    rmdir "$target/agents" 2>/dev/null || true
    if [ -d "$repo/adapters/claude/skills/$name" ]; then
        cp -R "$repo/adapters/claude/skills/$name"/. "$target/"
    fi
}

# stage_claude_skills <repo> <global|project> <dest dir>
#   Builds the Claude Code skills tree in <dest dir> from core/skills/,
#   adapters/claude/skills/, and (for global) global/skills/{_policy.md,_internal/_shared}.
stage_claude_skills() {
    local repo="$1" scope="$2" dest="$3" name dir
    mkdir -p "$dest"
    if [ "$scope" = "global" ]; then
        [ -f "$repo/global/skills/_policy.md" ] && cp "$repo/global/skills/_policy.md" "$dest/_policy.md"
        if [ -d "$repo/global/skills/_internal/_shared" ]; then
            mkdir -p "$dest/_internal/_shared"
            cp -R "$repo/global/skills/_internal/_shared"/. "$dest/_internal/_shared/"
        fi
        for name in $(shared_skill_names "$repo" global); do
            _stage_one_claude_skill "$repo" "$name" "$dest/_internal/$name"
        done
        if [ -d "$repo/adapters/claude/skills" ]; then
            for dir in "$repo/adapters/claude/skills"/*/; do
                [ -f "${dir}SKILL.md" ] || continue
                name="$(basename "$dir")"
                [ -d "$repo/core/skills/$name" ] && continue
                mkdir -p "$dest/_internal/$name"
                cp -R "$dir". "$dest/_internal/$name/"
            done
        fi
    elif [ "$scope" = "project" ]; then
        for name in $(shared_skill_names "$repo" project); do
            _stage_one_claude_skill "$repo" "$name" "$dest/$name"
        done
    else
        echo "shared skills: unknown scope '$scope'" >&2
        return 1
    fi
}

# install_shared_skills <repo> <global|project> <dest dir> <manifest key prefix> <label>
#   Copies the shared skills of the scope through the caller's manifest: a
#   missing file is written, an unedited earlier copy is updated, a local edit
#   is kept. A checkout without core/skills/ installs nothing.
install_shared_skills() {
    local repo="$1" scope="$2" dest="$3" prefix="$4" label="$5" name names count=0
    [ -d "$repo/core/skills" ] || return 0
    names="$(shared_skill_names "$repo" "$scope")" || return 1
    for name in $names; do
        manifest_copy_tree "$repo/core/skills/$name" "$dest/$name" "$prefix/$name"
        count=$((count + 1))
    done
    success "$label installed ($count shared skills)"
}
