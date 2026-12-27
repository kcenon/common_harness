---
status: Active
audience: maintainer
last_reviewed: 2026-12-27
supersedes: []
superseded_by: null
---

# Design: Antigravity CLI (`agy`) Adapter

> **Status**: implemented (`#1147`, see [docs/guides/ANTIGRAVITY.md](../guides/ANTIGRAVITY.md))
> **Audience**: common_harness maintainers
> **Related**: [tool-neutral-layout.md](tool-neutral-layout.md), [#1124](https://github.com/kcenon/common_harness/issues/1124) (Gemini CLI adapter), [#1146](https://github.com/kcenon/common_harness/issues/1146) (retire command guard hooks), [#1147](https://github.com/kcenon/common_harness/issues/1147) (lightweight `agy` adapter)

## Motivation

On 2026-06-18 Google transitioned consumer tiers of Gemini CLI (Google AI Pro/Ultra and free individual accounts) to **Antigravity CLI (`agy`)**, while paid API key and enterprise Code Assist users remain on Gemini CLI (fact G6 in [tool-neutral-layout.md](tool-neutral-layout.md)).

Although Gemini CLI and Antigravity CLI share a few paths (`~/.agents/skills/`, `.agents/skills/`), `agy` uses separate global configuration paths (`~/.gemini/config/AGENTS.md` and `~/.gemini/config/agents/<name>/agent.md` vs `~/.gemini/GEMINI.md` and `~/.gemini/agents/<name>.md`) and a stricter agent frontmatter schema (`commandExecutionPolicy`, tool allowlist).

Following `#1146`, `common_harness` retired client-side command guard hooks (`PreToolUse`/`BeforeTool`) across all tools in favor of non-bypassable native boundaries. The `agy` adapter (`#1147`) is therefore a **lightweight adapter** providing agent definitions, shared global instructions, and manifest-tracked install/verify/uninstall without generating `adapters/antigravity/hooks/` or touching `~/.gemini/config/hooks.json`.

## Verified Antigravity CLI (`agy`) Facts

| ID | Fact | Source / Basis |
|---|---|---|
| A1 | Global instructions load from `~/.gemini/config/AGENTS.md` (and `~/.gemini/GEMINI.md`); workspace rules load from `AGENTS.md` / `GEMINI.md` and `.agents/rules/*.md`. | `antigravity.google/docs/rules/` & `agy` builtin `agy-customizations` skill |
| A2 | Skills load from `~/.agents/skills/` and `.agents/skills/` (`disable-model-invocation: true` supported natively). | `antigravity.google/docs/cli/gcli-migration/`, `agy-customizations` |
| A3 | Global custom agents load from `~/.gemini/config/agents/<name>/agent.md` (and workspace `.agents/agents/<name>/agent.md`). Frontmatter supports `name`, `description`, `mainAgent`, `subagent`, `model`, `tools` (omitting shell/write tools enforces read-only), `commandExecutionPolicy: off`, `skills`, `inheritMcp`, and `inheritCustomizations`. | `antigravity.google/docs/cli/commands/agents/`, verified with `tests/cross-tool/agents/agy-ro-writer.md` |
| A4 | Hooks (if a user configures custom project/user hooks) live separately in `~/.gemini/config/hooks.json` / `.agents/hooks.json` and are left untouched by `common_harness`. | `antigravity.google/docs/hooks/`, `#1146` |

## Target Layout & Coexistence

| Artifact | Gemini CLI (`adapters/gemini/`) | Antigravity CLI (`adapters/antigravity/`) | Coexistence Strategy |
|---|---|---|---|
| Global instructions | `~/.gemini/GEMINI.md` | `~/.gemini/config/AGENTS.md` | Separate files; installing both tools never causes one manifest to overwrite or prune the other. |
| Project instructions | `AGENTS.md` | `AGENTS.md` | Shared (`AGENTS.md`). |
| Skills | `~/.agents/skills/`, `.agents/skills/` | `~/.agents/skills/`, `.agents/skills/` | Shared once under `~/.agents/.install-manifest.json`. |
| Agent roles | `~/.gemini/agents/<name>.md` | `~/.gemini/config/agents/<name>/agent.md` | Separate layouts and generated frontmatter schemas in `tools/gen_agents.py`. |
| Manifest | `~/.gemini/.install-manifest.json` | `~/.gemini/config/.install-manifest-agy.json` | Separate manifest filenames avoid colliding when `~/.gemini/` and `~/.gemini/config/` coexist on one machine. |
| Hooks (`hooks.json`) | Legacy `BeforeTool` pruned on reinstall (`#1146`) | **Not managed** (user `hooks.json` untouched) | Rely on `agy` native command execution approvals and OS/Git boundaries (`#1146`). |

## Implementation Plan (`#1147`)

1. Extend `tools/gen_agents.py` to generate `adapters/antigravity/agents/<name>/agent.md` from `core/agents/<name>.md` (setting `mainAgent: false`, `subagent: true`, `commandExecutionPolicy: off`, and `tools: [read_file, send_message]` when `writes: false`, matching `tests/cross-tool/agents/agy-ro-writer.md`).
2. Add `scripts/lib/antigravity-target.{sh,ps1}` using `~/.gemini/config` (or `$ANTIGRAVITY_HOME`) and `.install-manifest-agy.json` to install, verify, and uninstall `agents/<name>/agent.md` and `AGENTS.md` without overwriting user-edited files (`AGENTS.md.claude-config` aside copy) and without touching `~/.gemini/config/hooks.json` or `config.json`.
3. Register `antigravity` (with CLI alias `agy`) in `scripts/lib/install-prompts.sh`, `scripts/lib/InstallPrompts.psm1`, `scripts/{install,verify,clean-install}.{sh,ps1}`, and `bootstrap.{sh,ps1}`.
4. Add unit/integration tests (`tests/scripts/test-install-antigravity.{sh,ps1}`), wire into `.github/workflows/validate-hooks.yml`, and add `docs/guides/ANTIGRAVITY.md`.
