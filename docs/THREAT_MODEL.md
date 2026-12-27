# Threat Model

**Status**: Active (`hooks` v4.0.0 / `settings-schema` v2.0.0)

This document records the security boundaries, trust assumptions, and residual
risks of `common_harness` after retiring LLM `PreToolUse` / `BeforeTool`
command guard hooks (`core/guards/`, `--guard-ask-mode`, `CLAUDE_GUARD_*`) in
favor of non-bypassable native, OS, Git, and server-side boundaries. The
cross-machine memory sync threat model was previously removed in #1129.

---

## Security Architecture: Hard Boundaries

Best-effort shell regex/tokenizer inspection in `PreToolUse` or `BeforeTool`
hooks is fundamentally bypassable by quoting, subshells, aliases, or helper
scripts and frequently triggers interactive fatigue prompts on benign commands.
`common_harness` therefore delegates enforcement to layers the model cannot
override:

| Layer | Enforced By | Covers | Residual Risk |
|---|---|---|---|
| **Native permission deny (`Claude Code`)** | `global/settings.json`, `global/settings.windows.json` (`permissions.deny`, `disableBypassPermissionsMode: "disable"`) | `Read(...)` blocks on sensitive files/keys (also blocking `Edit`/`Write` and sandboxed Bash reads on macOS/Linux); 7 hard-deny `Bash(...)` prefix rules (`rm -rf /:*`, `rm -rf ~:*`, `chmod 777:*`, `gh repo delete:*`, `git push origin main:*`, `git push origin master:*`, `git push origin develop:*`) | Native `Bash(...)` deny matches command prefixes and does not parse obfuscated wrappers (`bash -c "..."`, env aliases). Unmatched destructive commands are judged by the auto mode classifier (`defaultMode: "auto"`), a model that can allow what a person would refuse. An allowlisted command such as `git push` or `gh pr merge` can run without the classifier, because the profiles do not set `autoMode.classifyAllShell`. On Windows there is no OS Bash sandbox. |
| **OS Sandbox (`Claude Code` POSIX)** | `sandbox.enabled: true`, `network.allowedDomains` | Confines shell writes to the workspace (`allowWrite: ["~/.npm"]`), restricts outbound domains, and applies `Read(...)` deny patterns inside `sandbox-exec`/Landlock | `excludedCommands` (`docker *`, `watchman *`, `gh *`) and `allowUnsandboxedCommands` retries that the auto mode classifier or an allow rule approves run outside the sandbox; relies on `permissions.allow` staying narrow. |
| **Codex CLI Native Controls** | `adapters/codex/config/config.{posix,windows}.toml` + `adapters/codex/rules/default.rules` | `sandbox_mode = "workspace-write"`, `network_access = false`, `approval_policy = "on-request"`, plus `execpolicy` `forbidden` rules for `rm` of `/` and `gh repo delete` | User-owned `config.toml` and user-edited `rules/default.rules` are preserved by the installer (`*.claude-config` written aside); no secret-file read deny in Codex equivalent to Claude Code's sandbox rules. |
| **Gemini CLI Native Controls** | Gemini CLI built-in tool approval policies (`~/.gemini/settings.json` only sets `context.fileName`) | Native confirmation prompts and workspace boundaries | `common_harness` installs instructions, agent definitions, and `context.fileName` only; runtime command safety relies on Gemini CLI's built-in sandbox/approvals. |
| **Local Git Hooks** | `hooks/pre-commit`, `hooks/commit-msg`, `hooks/pre-push` | Blocks direct pushes to `main`/`develop`, rejects non-Conventional commits, AI attribution, and disallowed languages inside `.git/hooks/` | Bypassable locally via `--no-verify` unless paired with server-side protection. |
| **Server-Side Repository Controls** | GitHub branch protection + `.github/workflows/validate-pr-target.yml` + required CI checks | Non-bypassable block on direct pushes to `main`/`develop` and PR merges with failing CI (`gh pr checks`) | Depends on GitHub branch protection settings remaining enabled on the hosted repository. |

## Supply Chain and Installer Boundaries

- **Anthropic installer pinning**: `bootstrap.{sh,ps1}` and `scripts/install.{sh,ps1}` pin SHA-256 hashes (`hooks/lib/installer-fetch.sh`, `InstallerFetch.psm1`) validated against upstream changes (`scripts/check-installer-pins.sh`).
- **Atomic deployment & manifest tracking**: installers stage settings and verify hook/library copies before publishing `settings.json` and track managed hashes in `.install-manifest.json` so reinstalls do not silently overwrite local edits and cleanly prune retired legacy guard files.
- **No silent downgrade on migration**: when a user has manually customized `~/.codex/hooks.json` referencing removed `pre-tool-use.(sh|ps1)`, the installer/verifier preserves the file and emits a warning instead of overwriting user data; for `~/.gemini/settings.json`, invalid JSON is preserved intact with a `settings.json.claude-config` aside copy.
