# Codex CLI Adapter

The installers configure global instructions, shared skills, agent roles, `config.toml`, and native command rules for [Codex CLI](https://developers.openai.com/codex/rules) alongside Claude Code ([#1078](https://github.com/kcenon/common_harness/issues/1078), [#1083](https://github.com/kcenon/common_harness/issues/1083), and `#1146`).

In `hooks` v4.0.0 (`#1146`), client-side `PreToolUse` command guard hooks (`hooks/pre-tool-use.*`, `hooks/guards/`, `hooks/lib/`, `hooks.json`, and `/hooks` trust steps) were retired in favor of Codex CLI's native `execpolicy` rules (`rules/default.rules`) and sandbox (`config.toml`).

## What Is Installed

Everything goes under `$CODEX_HOME`, which is `~/.codex` unless set. Nothing under `~/.claude` or `.claude` is read or written.

| Path | From | What it is |
|---|---|---|
| `agents/*.toml` | `adapters/codex/agents/` | The nine agent roles (generated from `core/agents/*.md`) |
| `AGENTS.md` | `core/instructions/global.md.tmpl` | Rendered shared global instructions |
| `config.toml` | `adapters/codex/config/config.posix.toml` (POSIX), `config.windows.toml` (Windows) | The settings template, written only where no `config.toml` exists; see [Config Template and Command Rules](#config-template-and-command-rules) |
| `rules/default.rules` | `adapters/codex/rules/` | Native Codex `execpolicy` command rules |
| `.install-manifest.json` | generated | SHA-256 of each installed file, so a reinstall detects local edits |

An existing `config.toml` is never overwritten. Every tool selection also installs the shared tree in `~/.agents/` (instructions, rules, skills) under its own manifest; see [docs/install.md](../install.md#tool-selection).

### Files That Are Already There

Three of these files may exist before the install, written by the user or by Codex: `config.toml`, `rules/default.rules`, and `AGENTS.md`. Each is placed by one rule, and the installer prints which case it met:

| What is in `$CODEX_HOME` | What the installer does |
|---|---|
| No such file | Writes it and records its hash in `.install-manifest.json` |
| The file an earlier install wrote, unedited (its hash is the recorded one) | Replaces it with the current version, or leaves it when it is already current |
| A file the user wrote (no recorded hash) | Keeps it byte for byte and writes the new version beside it as `<name>.claude-config` |
| A file an earlier install wrote and the user, or Codex, edited since | Keeps the edited file and writes the new version beside it as `<name>.claude-config` |

Codex itself may edit `config.toml` (for trust or project state) and `rules/default.rules` (appending allowed commands). After that, a reinstall keeps the file and writes `config.toml.claude-config` or `rules/default.rules.claude-config`. Codex reads neither `.claude-config` file: copy what you want from it. `tests/scripts/test-install-codex.{sh,ps1}` test all cases for these three files.

## Turning It On

```bash
# POSIX: the shared tree and Codex only; ~/.claude is not touched
./scripts/install.sh --tools codex
./scripts/verify.sh --tools codex

# POSIX: a Claude Code install and Codex in one run
./scripts/install.sh --type 1 --tools claude,codex
./scripts/verify.sh --tools claude,codex
```

```powershell
# Windows
./scripts/install.ps1 -Tools codex          # or claude,codex
./scripts/verify.ps1 -Tools codex
```

Without `--tools`, the installers detect tools on `PATH` (or prior manifests), so a machine with `codex` on `PATH` includes the Codex target by default. Legacy flags `--codex-only`, `INSTALL_CODEX=only`, `--codex`, `INSTALL_CODEX=y`, `verify.ps1 -CodexOnly`, and `-Codex` remain supported. No `jq` dependency is required for the Codex adapter.

## Migration from Legacy Hooks (`< hooks v4.0.0`)

Reinstalling over an older Codex install automatically:
- Prunes unedited legacy files (`hooks/pre-tool-use.*`, `hooks/guards/*`, `hooks/lib/*`, and an unedited `hooks.json`) tracked in `.install-manifest.json`.
- Preserves any user-customized `~/.codex/hooks.json` untouched and emits a warning if it still references removed `pre-tool-use.sh` or `pre-tool-use.ps1` so you can remove the stale entry manually.

## Agent Roles

The nine agent roles are generated for Codex from the same role files as for Claude Code (#1081): `python3 tools/gen_agents.py` writes `adapters/codex/agents/<name>.toml` from `core/agents/<name>.md`. `verify` checks each role under `~/.codex/agents/`.

| Role | `writes` | Enforced on Codex |
|---|---|---|
| `analyst` | true | Not needed |
| `documentation-writer` | true | Not needed |
| `refactor-assistant` | true | Not needed |
| `code-reviewer` | false | No |
| `codebase-analyzer` | false | No |
| `dependency-auditor` | false | No |
| `qa-reviewer` | false | No |
| `structure-explorer` | false | No |
| `test-strategist` | false | No |

What a generated file holds, and why:

- Only `name`, `description` and `developer_instructions`, the three keys Codex requires (fact X9). Codex drops a role when its file has an unknown key, so Claude Code settings (`model`, `tools`, `maxTurns`, `memory`) are omitted.
- No `sandbox_mode`: an agent file cannot override the session sandbox, so the six read-only roles include an explicit read-only instruction on their first line and rely on the session sandbox if strict read-only execution is required.

## Config Template and Command Rules

Each key and rule was checked against the Codex configuration documentation and `codex-cli 0.172.0` (facts X13, X15, X16 of the [design](../design/tool-neutral-layout.md#codex-cli)).

### config.toml

`adapters/codex/config/config.posix.toml` (installed by `install.sh`) and `config.windows.toml` (installed by `install.ps1`). The installer writes the template as `config.toml` only where none exists; an existing `config.toml` is kept with the template written beside it as `config.toml.claude-config`.

| Key | Value | Why | Checked with |
|---|---|---|---|
| `approval_policy` | `"on-request"` | Codex asks before a command leaves the sandbox | Config reference (`on-request`, `never`, granular; `untrusted` unsupported, `on-failure` deprecated); `codex --help` lists `on-request` and `never` |
| `sandbox_mode` | `"workspace-write"` | Commands write in the workspace only | Config reference; `codex --help` (`-s`) lists the three values |
| `sandbox_workspace_write.network_access` | `false` | No outbound network from sandboxed commands | Config reference (boolean) |
| `features.hooks` | `true` | Keeps user-defined lifecycle hooks enabled if present; on by default | Config reference and `codex doctor` |
| `windows.sandbox` (Windows only) | `"elevated"` | Native Windows sandbox (`elevated` needs one-time admin setup; `mxc` or `unelevated` are alternatives depending on host support) | Config reference (`mxc`, `elevated`, `unelevated`) |

`tests/scripts/test_codex_config.py` validates both templates offline: valid TOML, every key present in `KNOWN_KEYS` with an allowed value, no `[hooks]` table inside `config.toml`, no disabling of sandbox or approvals, and exact parity between POSIX and Windows aside from `[windows]`.

### rules/default.rules

`adapters/codex/rules/default.rules` defines native `execpolicy` `prefix_rule(...)` blocks evaluated directly by Codex CLI before shell execution:

| Rule | Decision | Justification |
|---|---|---|
| `rm` with `-r`, `-R`, `-rf`, `-fr`, `-Rf`, `-fR` or `--recursive`, then `/` | `forbidden` | Blocks recursive delete of `/` |
| `gh repo delete` | `forbidden` | Blocks irreversible repository deletion |

Only `forbidden` rules are shipped (no `allow` rules bypass sandbox approval prompts). The file is placed with the same ownership rule as `config.toml`, and `verify` checks that every shipped `prefix_rule(...)` block remains present so user-approved `allow` rules appended by Codex do not trigger drift. `tests/scripts/test_codex_config.py` verifies the grammar and `match` / `not_match` examples.

## Global Instructions (`AGENTS.md`)

Since #1079 the Codex target writes `$CODEX_HOME/AGENTS.md` rendered from `core/instructions/global.md.tmpl` for the active `CONTENT_LANGUAGE` policy (from CLI/environment, else recorded in `~/.claude/settings.json`, else `english`).

Codex stops loading instruction files once combined size reaches `project_doc_max_bytes` (32 KiB default, fact X8). `tests/scripts/test-shared-instructions.sh` fails if global or project instructions approach that limit.

`verify --tools codex` marks `AGENTS.md` in sync when it matches any supported policy rendering of `global.md.tmpl`. A project's `AGENTS.md` is written by the project install (`--type 2`/`3` or `scripts/init-project.*`).

## Rules Read on Demand

Codex has no counterpart to Claude Code's path-triggered `paths:` rules. The project `AGENTS.md` lists a `Rules Read on Demand` routing table pointing to `.agents/rules/<area>/<name>.md` and `rules/reference/` so any agent can open matching guidelines explicitly before editing files in those paths. Both `~/.agents/rules/` (global) and `.agents/rules/` (project) ship from `core/rules/`.

## Skills

Codex discovers skills in `~/.agents/skills/` and `.agents/skills/` (fact X1). `core/skills/` holds tool-neutral skills deployed there:

| Scope | Skills | Installed to |
|---|---|---|
| Global | `branch-cleanup`, `ci-fix`, `doc-index`, `doc-review`, `evidence-pack`, `implement-all-levels`, `issue-create`, `issue-work`, `pr-work`, `preflight`, `release`, `research`, `risk-control`, `sonar-fix`, `soup-inventory`, `traceability` | `~/.agents/skills/`, by every tool selection |
| Project | `api-design`, `ci-debugging`, `code-quality`, `coding-guidelines`, `doc-update`, `documentation`, `git-status`, `performance-review`, `pr-review`, `project-workflow`, `security-audit` | `.agents/skills/`, by project install and `scripts/init-project.*` |

Claude-specific skills (`fleet-orchestrator`, `harness`, `memory-review`) stay in `adapters/claude/skills/`. For `issue-work`, `pr-work`, and `release`, Codex gets the shared solo/batch workflow (`core/skills/`) while Claude-only `--team` / `--auto-restart` extensions remain in `adapters/claude/skills/`. `tools/gen_skills.py` writes `agents/openai.yaml` (`allow_implicit_invocation: false`) for skills with `disable-model-invocation: true`.

## Removing It

`./scripts/install.sh --uninstall codex` (Windows: `.\scripts\install.ps1 -Uninstall codex`) deletes tracked files listed in `~/.codex/.install-manifest.json` whose bytes remain unedited, leaving `config.toml`, user-edited `rules/default.rules`, `~/.agents/`, `~/.claude/`, auth, and session history intact. If a kept `hooks.json` still references removed `pre-tool-use.(sh|ps1)`, the uninstaller prints a reminder to remove it manually.

`./scripts/clean-install.sh --tools codex` (Windows: `.\scripts\clean-install.ps1 -Tools codex`) backs up installer-managed Codex paths to `~/.agents/backups/clean-install-<timestamp>/codex/` and performs a clean reinstall, keeping `auth.json`, sessions, history, and logs intact (see [Clean Install](../install.md#clean-install)).
