# Hook Configuration Guide

This document describes the active hooks and native boundary replacements in `common_harness` (`hooks` v4.0.0, `settings-schema` v2.0.0).

## Overview

In `hooks` v4.0.0 (`settings-schema` v2.0.0), LLM-invoked command security guard hooks (`core/guards/`, `PreToolUse` command guards in Claude Code, `PreToolUse` hooks in Codex CLI, `BeforeTool` hooks in Gemini CLI, `--guard-ask-mode`, and `CLAUDE_GUARD_*`) were retired. Non-bypassable native boundaries replace best-effort shell parsing in hook scripts:

- **Claude Code `permissions.deny` and OS sandbox**: hard-deny rules for sensitive files and high-risk commands (`rm -rf /:*`, `rm -rf ~:*`, `chmod 777:*`, `gh repo delete:*`, `git push origin main:*`, `git push origin master:*`, `git push origin develop:*`), `disableBypassPermissionsMode: "disable"`, and OS sandbox restrictions (`allowUnsandboxedCommands` retries judged by the auto mode classifier).
- **Codex CLI native controls**: `config.toml` (`approval_policy = "on-request"`, `sandbox_mode = "workspace-write"`, `network_access = false`) and `rules/default.rules` native `execpolicy` `prefix_rule(...)` blocks (`rm` of `/` and `gh repo delete`).
- **Git repository hooks (`hooks/`)**: `commit-msg`, `pre-commit`, and `pre-push` enforced by Git itself when running `git` in the repository.
- **Server-side GitHub controls**: repository branch protection and CI workflows (`validate-pr-target.yml`, `validate-hooks.yml`, `validate-skills.yml`).

## Hook Policy

`global/settings.json` and `global/settings.windows.json` keep only non-security lifecycle hooks that native permission settings do not replace:

| Event / matcher | Script | Role |
|---|---|---|
| `SessionEnd` | `adapters/claude/hooks/prune-permission-rules.{sh,ps1}` | Remove `permissions.allow` entries that match hard-deny or obsolete patterns |

See [ENFORCEMENT.md](ENFORCEMENT.md) for the complete boundary and enforcement matrix and [docs/hooks-ownership.md](docs/hooks-ownership.md) for single-owner rules.

### Shared libraries deployed to `~/.claude/hooks/lib/`

| Library | Source | Role |
|---|---|---|
| `CommonHelpers.psm1` | `adapters/claude/hooks/lib/` | PowerShell module imported by `prune-permission-rules.ps1` and `scripts/*.ps1` helpers |
| `validate-commit-message.sh` | `hooks/lib/` | Canonical attribution and format rule source referenced by `~/.agents/instructions.md` and `hooks/commit-msg` |
| `validate-language.sh` | `hooks/lib/` | Canonical `CLAUDE_CONTENT_LANGUAGE` validator referenced by `~/.agents/instructions.md` and `hooks/commit-msg` |

`hooks/lib/installer-fetch.sh` and `hooks/lib/InstallerFetch.psm1` are repository-side installer helpers and are not deployed to `~/.claude/hooks/lib/`.

## Global Configuration Details

### 1. Sensitive File Protection (`permissions.deny`)

`global/settings.json` and `global/settings.windows.json` enforce sensitive file protection natively via `permissions.deny` `Read(...)` rules (which block `Read`, `Edit`, and `Write`, and feed the OS sandbox read-deny on macOS and Linux).

- **Working-tree patterns (`**/`)**: `.env`, `.env.*`, `*.env`, `.envrc`, `.pem`, `.key`, `.p12`, `.pfx`, `*password*`, `secrets/`, `credentials/`, `passwords/`, `.aws/credentials`, `.aws/config`, and SSH private keys (`id_rsa`, `id_ed25519`, `id_ecdsa`, `id_dsa`).
- **Home-anchored rules (`~/`)**: see [ENFORCEMENT.md: Secrets outside the working directory](ENFORCEMENT.md#secrets-outside-the-working-directory) for per-file decisions (`~/.aws/`, `~/.netrc`, `~/.pypirc`, `~/.docker/config.json`, `~/.kube/config`, `~/.gnupg/`, `~/.config/gh/hosts.yml`, vs `~/.npmrc` and `~/.ssh` left readable on purpose).

### 2. Hard-Deny Bash Rules (`permissions.deny`)

Both global settings profiles deny the following `Bash(...)` patterns unconditionally:

- `Bash(rm -rf /:*)`
- `Bash(rm -rf ~:*)`
- `Bash(chmod 777:*)`
- `Bash(gh repo delete:*)`
- `Bash(git push origin main:*)`
- `Bash(git push origin master:*)`
- `Bash(git push origin develop:*)`

### 3. Session-End Housekeeping (`SessionEnd`)

`adapters/claude/hooks/prune-permission-rules.sh` (POSIX) and `adapters/claude/hooks/prune-permission-rules.ps1` (Windows) run on `SessionEnd` (timeout: 15s) to prune accumulated project-local `permissions.allow` rules that can never match or violate hygiene policy. Both fail non-blocking so session exit is never delayed or broken.

## Plugin Hooks (`plugin/hooks/hooks.json`)

The standalone plugin bundle owns two hooks:

### 1. Auto Formatting (`PostToolUse`)

Runs language formatters (`black`/`isort`, `prettier`, `clang-format`, `ktlint`, `gofmt`, `rustfmt`) after `Edit|Write` when installed on `PATH`. Owned exclusively by `plugin/hooks/hooks.json` (verified by `tests/scripts/test-no-duplicate-formatter.sh`).

### 2. Standalone Sensitive-File Fallback (`PreToolUse`)

For standalone plugin installs without the full global suite, `plugin/hooks/hooks.json` provides a lightweight `Edit|Write|Read` path check (`sensitive-file-guard`).

When `scripts/install.{sh,ps1}` installs the global settings profile, it writes `~/.claude/.full-suite-active` with `{"schema":1,"hooks":{"sensitive-file-guard":true,"dangerous-command-guard":false}}`. Seeing `"sensitive-file-guard": true`, the plugin hook exits `0` immediately so native `permissions.deny` handles file protection without duplicate prompts. Any missing, malformed, or unrecognized probe falls back safely to active checking (see [docs/plugin-vs-global.md](docs/plugin-vs-global.md)).

## Git Hooks (`.git/hooks/`)

Standard Git hooks installed by `./hooks/install-hooks.sh` (or `.\hooks\install-hooks.ps1` on Windows) enforce repository rules directly inside Git, independent of any AI coding tool:

| Hook | Source | Purpose |
|---|---|---|
| `pre-commit` | `hooks/pre-commit` | Runs `scripts/validate_skills.sh` when staged `SKILL.md` files change |
| `commit-msg` | `hooks/commit-msg` | Enforces Conventional Commits, AI attribution bans, and language rules via `hooks/lib/validate-commit-message.sh` and `hooks/lib/validate-language.sh` |
| `pre-push` | `hooks/pre-push` | Blocks direct pushes to protected branches (`main`, `develop`) and runs optional preflight/traceability checks |

Server-side GitHub branch protection and `validate-pr-target.yml` act as the non-bypassable backstop even if `--no-verify` is used locally.

## Migration from Older Releases (`< v4.0.0` / `settings-schema < 2.0.0`)

Re-running `scripts/install.sh` or `scripts/install.ps1` migrates existing installations automatically:

- **Claude Code (`~/.claude`)**: removes legacy `hooks.PreToolUse` guard registrations when updating `settings.json`, prunes unedited legacy guard files (`dangerous-command-guard.*`, `merge-gate-guard.*`, `bash-guard-dispatcher.*`, `bash-sensitive-read-guard.ps1`, `shell-env-secret-guard.ps1`, `hooks/guards/*`, `tokenize-shell.sh`, `timeout-wrapper.sh`) via `.install-manifest.json` while preserving locally edited files, and drops retired env keys (`CLAUDE_GUARD_ASK_MODE`, `CLAUDE_GUARD_AUTO_PROFILE`).
- **Codex CLI (`~/.codex`)**: prunes unedited legacy `hooks/pre-tool-use.*`, `hooks/guards/*`, `hooks/lib/*`, and unedited `hooks.json`; warns if a user-edited `hooks.json` still references `pre-tool-use.(sh|ps1)`.
- **Gemini CLI (`~/.gemini`)**: prunes unedited legacy `hooks/before-tool.*`, `hooks/guards/*`, and `hooks/lib/*`, and strips the legacy `common-harness-guards` (`before-tool.(sh|ps1)`) entry from `settings.json` `hooks.BeforeTool` while preserving all user settings and custom hooks.

## Windows Support (PowerShell)

Active global hooks and repo utilities ship both `.sh` and `.ps1` variants (`prune-permission-rules.{sh,ps1}` and `hooks/pre-push` / `hooks/pre-push.ps1`). Parity is checked by `tests/scripts/test-windows-hooks-parity.sh`, `tests/scripts/test-windows-settings-parity.sh`, and `tests/scripts/test-install-dual-variant.ps1`.

## Adding New Hooks

1. Prefer native tool controls (`permissions.deny`, sandbox rules, Codex `prefix_rule`) before adding any custom hook.
2. Assign a single canonical owner file in [docs/hooks-ownership.md](docs/hooks-ownership.md).
3. Provide both `.sh` and `.ps1` implementations in `adapters/claude/hooks/` when targeting Claude Code global settings.

## References

- [Claude Code Hooks Documentation](https://code.claude.com/docs/en/hooks)
- [Claude Code Settings Documentation](https://code.claude.com/docs/en/settings)
- [ENFORCEMENT.md](ENFORCEMENT.md)
- [docs/THREAT_MODEL.md](docs/THREAT_MODEL.md)
