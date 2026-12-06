---
status: Proposed
audience: maintainer
last_reviewed: 2026-12-06
supersedes: []
superseded_by: null
---

# Design: Antigravity CLI (`agy`) Adapter

> **Status**: proposed (pending live `tests/cross-tool/run-agy.sh` verification)
> **Audience**: common_harness maintainers
> **Related**: [tool-neutral-layout.md](tool-neutral-layout.md), [#1124](https://github.com/kcenon/common_harness/issues/1124) (Gemini CLI adapter)

## Motivation

On 2026-06-18 Google transitioned consumer tiers of Gemini CLI (Google AI Pro/Ultra and free individual accounts) to **Antigravity CLI (`agy`)**, while paid API key and enterprise Code Assist users remain on Gemini CLI (fact G6 in [tool-neutral-layout.md](tool-neutral-layout.md)).

Although Gemini CLI and Antigravity CLI share a small subset of paths (`~/.gemini/GEMINI.md`, `~/.agents/skills/`, `.agents/skills/`), their **hook registration paths, event names, hook JSON payloads, agent directory layouts, and rule frontmatter schemas differ**. A single `gemini` adapter cannot serve both tools cleanly. This document specifies a dedicated `adapters/antigravity/` adapter that coexists safely with `adapters/claude/`, `adapters/codex/`, and `adapters/gemini/`.

## Tool Facts (Antigravity CLI `agy`)

All facts below are **read (doc)** from `antigravity.google/docs` on `2026-12-06`. None has been promoted to **run** yet; `tests/cross-tool/run-agy.sh` is the verification runner that promotes them.

| ID | Fact | Source | Read | Mark |
|---|---|---|---|---|
| A1 | Antigravity CLI loads hooks from `~/.gemini/config/hooks.json` (global), `.agents/hooks.json` (workspace), and `<plugin>/hooks.json` (plugin). Hooks inside `~/.gemini/antigravity-cli/settings.json` are **not** loaded. | <https://antigravity.google/docs/hooks/> | 2026-12-06 | read (doc) |
| A2 | `hooks.json` maps named hook groups to event arrays (`SessionStart`, `PreToolUse`, `PostToolUse`, `PreInvocation`, `PostInvocation`, `Stop`). `PreToolUse` matches against verbatim tool names; the shell execution tool is `run_command`. | <https://antigravity.google/docs/hooks/> | 2026-12-06 | read (doc) |
| A3 | `PreToolUse` receives camelCase JSON on stdin: `hookEventName`, `cwd`, `toolCall.id`, `toolCall.name`, and `toolCall.args` (with `toolCall.args.CommandLine` for `run_command`). | <https://antigravity.google/docs/hooks/> | 2026-12-06 | read (doc) |
| A4 | `PreToolUse` returns JSON on stdout with `decision` (`"allow"`, `"auto_approve"`, `"deny"`, `"ask"`, `"force_ask"`, `"deny_unless_prior_grant"`) and optional `reason`, `overwrite`, and `permissionOverrides`. | <https://antigravity.google/docs/hooks/> | 2026-12-06 | read (doc) |
| A5 | Global instructions load from `~/.gemini/AGENTS.md`, `~/.gemini/GEMINI.md`, `~/.gemini/config/AGENTS.md`, `~/.gemini/config/GEMINI.md`, and `~/.gemini/config/rules/*.md`. Workspace rules load from `AGENTS.md`, `GEMINI.md`, and `.agents/rules/*.md`. | <https://antigravity.google/docs/rules/> | 2026-12-06 | read (doc) |
| A6 | Modular rule files in `rules/*.md` use YAML frontmatter with a `trigger` key (`always_on`, `glob` with comma-separated `globs`, `model_decision`, or `manual`). | <https://antigravity.google/docs/rules/>, <https://antigravity.google/docs/build-plugins/> | 2026-12-06 | read (doc) |
| A7 | Skills load from `~/.agents/skills/` and `.agents/skills/` (workspace `.gemini/skills/` is **not** recognized by `agy`). `SKILL.md` frontmatter supports `name`, `description`, and `disable-model-invocation: true`. | <https://antigravity.google/docs/cli/gcli-migration/>, <https://antigravity.google/docs/build-plugins/> | 2026-12-06 | read (doc) |
| A8 | Custom agents load from `~/.gemini/config/agents/<name>/agent.md` (global) and `.agents/agents/<name>/agent.md` (workspace), or `agents/<name>.md` inside plugins. Frontmatter supports `name`, `description`, `mainAgent`, `subagent`, `model`, `tools` (allowlist; omitting write/shell tools enforces read-only), `commandExecutionPolicy`, `skills`, `inheritMcp`, and `inheritCustomizations`. | <https://antigravity.google/docs/cli/commands/agents/>, <https://antigravity.google/docs/build-plugins/> | 2026-12-06 | read (doc) |

## Target Layout & Coexistence

| Artifact | Gemini CLI (`adapters/gemini/`) | Antigravity CLI (`adapters/antigravity/`) | Coexistence Strategy |
|---|---|---|---|
| Global instructions | `~/.gemini/GEMINI.md` | `~/.gemini/config/AGENTS.md` | Separate files; if both tools are installed on the same machine, neither overwrites the other's managed file. |
| Project instructions | `AGENTS.md` (via `context.fileName`) | `AGENTS.md` (native) | Shared; no extra file needed. |
| Skills | `~/.agents/skills/`, `.agents/skills/` | `~/.agents/skills/`, `.agents/skills/` | Shared; `disable-model-invocation: true` already present in `core/skills/` works natively on `agy` (A7). |
| Hook registration | `~/.gemini/settings.json` (`hooks.BeforeTool`) | `~/.gemini/config/hooks.json` (`PreToolUse`) | Separate files; `agy` ignores `settings.json` hooks (A1). |
| Hook entry & guards | `~/.gemini/hooks/before-tool.{sh,ps1}` | `~/.gemini/config/hooks/pre-tool-use.{sh,ps1}` | Separate directories and manifests (`~/.gemini/.install-manifest.json` vs `~/.gemini/config/.install-manifest-agy.json`). |
| Agent roles | `~/.gemini/agents/<name>.md` | `~/.gemini/config/agents/<name>/agent.md` | Separate paths and schemas (A8 vs G5). |
| On-demand rules | `AGENTS.md` routing table | `~/.gemini/config/rules/*.md` (`trigger: glob`) | See Open Risk below regarding `.agents/rules/`. |

## Hook Contract (`adapters/antigravity/hooks/pre-tool-use.{sh,ps1}`)

Unlike Codex and Gemini CLI (which lack an `ask` hook decision and must degrade exit 3 to a hard block), Antigravity CLI natively supports `"ask"` and `"force_ask"` (A4):

| `core/guards/` verdict | Antigravity `PreToolUse` JSON output (exit 0) |
|---|---|
| `allow` (exit 0) | `{"decision":"allow"}` |
| `block` (exit 2) | `{"decision":"deny","reason":"<guard stderr>"}` |
| `ask` (exit 3) | `{"decision":"force_ask","reason":"<guard stderr + optional remedy>"}` (or `"ask"` when `CLAUDE_GUARD_ASK_MODE` requests cached approvals) |
| Unreadable stdin, missing `jq`, missing guard, unexpected exit | `{"decision":"deny","reason":"antigravity pre-tool-use: ... (fail-closed)"}` (fail-closed) |

Notes:
- Input parsing reads `.toolCall.name` (allow non-`run_command` tools) and `.toolCall.args.CommandLine` (A3), plus `.cwd`.
- Using `"force_ask"` for destructive guard verdicts (`git reset --hard`, `git push --force`, `git clean -f`, etc.) prevents a broad "Always Allow" cache from silently bypassing the guard.
- Whether `agy` also treats raw exit code 2 without JSON stdout as a block must be verified by `tests/cross-tool/run-agy.sh exit2-reason` and `exit2-silent` before relying on exit codes alone.

## Open Risk: `.agents/rules/` Frontmatter Conflict

`common_harness` currently copies `core/rules/<area>/<name>.md` (which carry Claude Code's `paths:` / `alwaysApply:` frontmatter) directly into project `.agents/rules/` for Codex's routing table. Because `agy` automatically scans `.agents/rules/*.md` and expects a `trigger` key (A5, A6), we must verify via `tests/cross-tool/run-agy.sh rules-conflict`:

1. Does `agy` recurse into subdirectories under `.agents/rules/<area>/`, or only top-level `.agents/rules/*.md`?
2. Does `agy` silently skip, warn on, or unconditionally load a rule file that has `paths:` instead of `trigger:`?

Depending on the run result:
- If `agy` ignores subdirectories or files without `trigger:`, `tools/gen_rules.py` can emit `trigger: glob` rules cleanly into `~/.gemini/config/rules/` (or an Antigravity plugin's `rules/` directory) without touching `.agents/rules/`.
- If `agy` loads or warns on `.agents/rules/` files without `trigger:`, we must either add `trigger` handling or separate the Codex routing-table copy from `.agents/rules/`.

## Optional Distribution: Antigravity Plugin (`agy plugin`)

Antigravity supports bundling `skills/`, `agents/`, `rules/`, and `hooks.json` in a single versioned plugin directory validated by `agy plugin validate` (`~/.gemini/config/plugins/common-harness/`). Once Stage A1-A3 are verified, a generated plugin layout (analogous to `plugin/` for Claude Code) can provide one-command install and marketplace distribution across Antigravity CLI, App, and IDE.

## Staged Implementation Plan

| Stage | Deliverable | Depends on |
|---|---|---|
| A1 | Run `tests/cross-tool/run-agy.sh` on a signed-in `agy` installation; record verified results in this doc and `tool-neutral-layout.md`. | Signed-in `agy` binary |
| A2 | Implement `adapters/antigravity/hooks/pre-tool-use.{sh,ps1}` + unit tests (`tests/hooks/test-agy-hook.{sh,ps1}`). | A1 (hook payload & exit behavior) |
| A3 | Extend `tools/gen_agents.py` (`adapters/antigravity/agents/<name>/agent.md`) and `tools/gen_rules.py` (`trigger: glob` output) + unit tests. | A1 (`agent-ro` & `rules-conflict`) |
| A4 | Add `scripts/lib/antigravity-target.{sh,ps1}`, wire `--tools antigravity` (alias `agy`) into `install`, `verify`, `clean-install`, and `bootstrap`, plus `docs/guides/ANTIGRAVITY.md`. | A2, A3 |
