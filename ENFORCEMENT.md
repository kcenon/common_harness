# Enforcement Cheat Sheet

What gets blocked, by which boundary, and how it works. For the full hook and native-boundary reference, see [HOOKS.md](HOOKS.md). For prerequisites, see [PREREQUISITES.md](PREREQUISITES.md).

`common_harness` enforces safety constraints through **non-bypassable tool-native and VCS/server boundaries** rather than LLM PreToolUse shell-parsing hooks (`core/guards/` was retired in `hooks` v4.0.0). Workflow, style, and traceability rules remain instructions in `global/CLAUDE.md` and `core/instructions/global.md.tmpl` (installed as `~/.agents/instructions.md`).

## At-a-glance

| When this happens | Enforcing Layer | What happens | How to handle |
|---|---|---|---|
| `rm -rf /...`, `rm -rf ~...`, `chmod 777 ...`, `gh repo delete ...`, `git push origin main|master|develop ...` (exact prefix match in Claude Code) | `permissions.deny` `Bash(...)` rules (`global/settings.json`, `settings.windows.json`) | Tool call denied natively before shell execution | Use a narrow workspace-scoped command or push to a feature branch |
| `rm -rf /` or `gh repo delete` in Codex CLI | `adapters/codex/rules/default.rules` (`execpolicy` `forbidden`) | Denied natively by Codex before shell execution | Scope the path or run manually if truly intended |
| Unsandboxed / workspace-escaping command in Claude Code | Native OS sandbox (`sandbox.enabled: true`) and the auto mode classifier (`defaultMode: "auto"`, `disableBypassPermissionsMode: "disable"`) | Sandboxed commands cannot write outside workspace; the classifier judges unsandboxed or unmatched commands instead of asking the user for each one. A command that matches a `permissions.allow` rule can run without the classifier | Inspect the command cleanly or scope it inside the workspace |
| Sandbox-escaping or network command in Codex CLI | `config.toml` (`approval_policy = "on-request"`, `sandbox_mode = "workspace-write"`, `network_access = false`) | Codex blocks unpermitted writes/network and prompts when leaving sandbox | Scope inside workspace or approve interactively |
| Direct push to `main` or `develop` via Git | `hooks/pre-push` (local Git hook) + GitHub branch protection | Local push exits 1; server-side branch protection rejects unauthorized direct pushes | Open a PR from a work branch; squash-merge |
| Read, Edit, or Write on `.env`, `.pem`, `.key`, `secrets/`, `credentials/`, SSH keys, AWS credentials, or home credential files | `permissions.deny` `Read(...)` rules (also blocks Edit/Write on Claude Code 2.1.228+) + standalone plugin fallback `sensitive-file-guard` | Tool call denied | Reference env var names instead of reading secret files |
| `cat .env`, `grep AWS_ ~/.aws/credentials`, `cat ~/.netrc` via Bash | Bash sandbox read-deny derived from `Read(...)` rules (macOS, Linux) | Read denied inside sandbox | Use non-secret config or handle credentials out-of-band |
| `Edit`/`Write` on a file not yet read | Native Edit/Write tool contract | Tool error | Call `Read` on the exact path, then retry |
| `git commit -m "..."` in a repo with hooks installed | `hooks/commit-msg` (Git hook) | Rejects non-Conventional Commits, AI/Claude attribution, disallowed language, emojis | Rewrite to `type(scope): description`, follow `CLAUDE_CONTENT_LANGUAGE`, drop attribution |
| `gh pr create --base main` (head is neither `develop` nor `release/*`) | `.github/workflows/validate-pr-target.yml` (server-side) | PR auto-closed with a comment | Target `develop` instead |
| `SessionEnd` permission-rule accumulation | `adapters/claude/hooks/prune-permission-rules.{sh,ps1}` | Prunes stale/invalid project-local `permissions.allow` rules on exit | Automatic on session end |

## Covered by Instructions, Git Hooks, and CI

| Rule | Enforcing Layer |
|---|---|
| Conventional Commits, no attribution, no emojis in commits | `hooks/commit-msg` git hook; `settings.json` `attribution: ""` |
| PR / issue / release text follows `CLAUDE_CONTENT_LANGUAGE` and carries no attribution | Shared instruction in `core/instructions/global.md.tmpl` (`~/.agents/instructions.md`) + `hooks/lib/validate-language.sh` |
| PRs into `main` come from `develop` or `release/*` | `validate-pr-target.yml` (server-side) and GitHub branch protection |
| Squash-only merges and green CI gate | GitHub repository merge settings and required status checks |
| No `git merge` / `rebase` / `pull` on a dirty tree | Git itself refuses unsafe working-tree merges/rebases |
| Code formatting after edits | Plugin `PostToolUse` formatter (`plugin/hooks/hooks.json`) |
| Review loops between orchestrator, worker, and reviewer | `harness` skill templates and [verification-contract.md](adapters/claude/skills/harness/reference/verification-contract.md); verified in CI by `tests/scripts/test-verification-contract.sh` |

## Secrets outside the working directory

The `**/` patterns in `permissions.deny` are relative to the working directory, and so is the Bash sandbox read-deny that Claude Code builds from them. They deny a matching file at any depth under the directory the session runs in, and nowhere else.

A credential file in the home directory therefore needs its own `Read(~/...)` rule, which denies it from every working directory. That rule also becomes a sandbox read-deny, stopping both the Read tool and sandboxed shell reads of the file. Each file's rule reflects an explicit safety vs usability trade-off (#973, #982):

| File | Decision | Cost / Notes |
|---|---|---|
| `~/.aws/credentials`, `~/.aws/sso/cache/`, `~/.aws/cli/cache/` | Denied | `sandbox.network.allowedDomains` lists no AWS endpoint. |
| `~/.netrc` | Denied | Sandboxed tools lose netrc auth and fail explicitly rather than leaking credentials; retry unsandboxed or use a credential helper. |
| `~/.pypirc` | Denied | Prevents unintended credential reads during packaging inspection; upload workflows run with explicit user approval. |
| `~/.docker/config.json` | Denied | `docker *` is in `sandbox.excludedCommands`, so standalone `docker` invocations are unaffected. |
| `~/.kube/config` | Denied | No cluster endpoint is allow-listed in `allowedDomains`. |
| `~/.gnupg/` | Denied | Prefer Git SSH commit signing (`gpg.format=ssh`); the sandbox blocks agent Unix sockets. |
| `~/.config/gh/hosts.yml` | Denied | `gh *` is excluded from sandbox in POSIX profile; compound/sandboxed invocations fail loudly rather than exposing OAuth tokens. |
| `~/.npmrc` | Readable on purpose | Denying `~/.npmrc` causes npm to silently fall back to the public registry instead of private registries. Keep tokens in `${NPM_TOKEN}`, not plaintext. |
| `~/.ssh` private keys | Readable on purpose | Sandboxed `git commit` signed via `gpg.format=ssh` reads the key directly because the sandbox blocks `ssh-agent` sockets. |

Note for Windows: Windows lacks Claude Code's OS-level Bash sandbox, so `Read(...)` deny rules protect `Read`/`Edit`/`Write` tool calls while the auto mode classifier (`defaultMode: "auto"`) is the primary shell execution boundary. The classifier is a model and can allow what a person would refuse; to review each command instead, set `permissions.defaultMode` to `"default"`.

## Native-First Policy

Every custom hook or script must justify why native controls (`permissions.deny`, OS sandbox, Codex `rules/default.rules`, Git hooks, or server-side branch protection) cannot replace it. Once an upstream tool provides a native equivalent, remove the custom hook rather than maintaining brittle regex/shell-parser layers.

| Remaining hook | Why not native? |
|---|---|
| `prune-permission-rules.{sh,ps1}` (`SessionEnd`) | Claude Code does not automatically prune stale project-local `permissions.allow` entries across schema updates. |
| `plugin/hooks/hooks.json` (`PostToolUse` formatter + probe-gated fallback `sensitive-file-guard`) | Automatic multi-language formatting after edits; lightweight fallback for plugin-only users without full-suite `permissions.deny`. |
| Repository `.git/hooks/` (`pre-commit`, `commit-msg`, `pre-push`) | Runs inside Git natively regardless of which editor or agent invoked `git`. |

## CI gates (server-side)

| Workflow | What it checks | Blocking? |
|---|---|---|
| `validate-hooks.yml` | `tests/hooks/test-runner.{sh,ps1}`, installer/verifier tests, shellcheck on hooks | Yes |
| `validate-skills.yml` | SKILL.md schema, rule frontmatter, README lint, context budget, generators | Yes |
| `validate-pr-target.yml` | Auto-closes PRs targeting `main` from non-`develop` branches | Yes |
| `post-release-develop-reset.yml` | Recreates `develop` from `main` after a release merge | Informational |

## See also

- [HOOKS.md](HOOKS.md) — hook inventory, migration notes, and configuration details.
- [docs/THREAT_MODEL.md](docs/THREAT_MODEL.md) — hard-boundary security model and residual risks.
- [PREREQUISITES.md](PREREQUISITES.md) — install commands per OS.
- [docs/branching-strategy.md](docs/branching-strategy.md) — branch model and CI policy.
- [core/instructions/global.md](core/instructions/global.md) — shared agent instructions.
