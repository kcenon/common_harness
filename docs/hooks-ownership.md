# Hooks Ownership

Claude Code merges the `hooks` arrays from every active settings source
(user, project, enterprise, plugins) without deduplication. Every entry
runs. To prevent latency and message noise from duplicate registrations,
each hook has exactly one canonical owner file; other surfaces must not
declare it.

`tests/scripts/test-no-duplicate-formatter.sh` enforces this for the
PostToolUse formatter. Extend the script when introducing new hooks
that could be registered from multiple surfaces.

## Ownership Table

| Layer / Event | Matcher | Hook / Rule | Owner file |
|---|---|---|---|
| `SessionEnd` (Claude Code) | — | `prune-permission-rules.{sh,ps1}` | `global/settings.json` + `global/settings.windows.json` |
| `PostToolUse` (Plugin) | `Edit\|Write` | inline formatter (`black`/`isort`/`prettier`/`clang-format`/`ktlint`/`gofmt`/`rustfmt`) | **`plugin/hooks/hooks.json`** (canonical; do not duplicate in settings files) |
| `PreToolUse` (Plugin fallback) | `Edit\|Write\|Read` | inline `sensitive-file-guard` (stands down when `~/.claude/.full-suite-active` sets `sensitive-file-guard: true`) | **`plugin/hooks/hooks.json`** |
| `permissions.deny` (Claude Code) | `Read(...)`, `Bash(...)` | Sensitive-file read/write blocks and hard-deny command prefixes | `global/settings.json` + `global/settings.windows.json` |
| Codex CLI native rules | — | `prefix_rule(...)` (`forbidden`) | `adapters/codex/rules/default.rules` |
| Git repository hooks | `pre-commit`, `commit-msg`, `pre-push` | Skill validation, commit message/language validation, protected branch check | `hooks/` (installed to `.git/hooks/`) |

"`global/settings.json` + `global/settings.windows.json`" means the
same hook or rule set is installed from either file depending on OS;
only one of the two files is the active surface at runtime, so there
is no duplicate execution.

Legacy `PreToolUse` / `BeforeTool` command guard hooks (`core/guards/`,
`dangerous-command-guard.*`, `merge-gate-guard.*`,
`bash-guard-dispatcher.*`, `bash-sensitive-read-guard.ps1`,
`shell-env-secret-guard.ps1`, `adapters/codex/hooks/pre-tool-use.*`,
and `adapters/gemini/hooks/before-tool.*`) were retired in `hooks`
v4.0.0. Reinstalling automatically prunes unedited legacy hook files and
cleans up Gemini CLI's `common-harness-guards` `BeforeTool` entry; see
[HOOKS.md](../HOOKS.md#migration-from-older-releases--v400--settings-schema--200)
for migration behavior.

`scripts/backup.sh` and `scripts/backup.ps1` do not copy installed hook
scripts back into the repository (#1089). Hooks are repository sources,
not user data: place any edits in `adapters/claude/hooks/` and verify
installed copies with `scripts/verify.{sh,ps1}`.

For standalone vs full-suite plugin probe behavior (`~/.claude/.full-suite-active`),
see [docs/plugin-vs-global.md](plugin-vs-global.md).

## Adding a new hook

1. Confirm native tool controls (`permissions.deny`, sandbox rules, Codex
   `prefix_rule`, or Git hooks) cannot enforce the constraint directly.
2. Choose a single owner file from the table above (typically
   `global/settings.json` + `global/settings.windows.json` for OS-wide
   hooks, or `project/.claude/settings.json` for project-scoped ones).
3. Do not add the same entry to any other file.
4. Provide paired `.sh` and `.ps1` variants in `adapters/claude/hooks/`.
5. If the hook could reasonably be registered from multiple surfaces,
   extend `tests/scripts/test-no-duplicate-formatter.sh`.
