# common_harness Documentation Index

Central navigation index for active documentation under `docs/`. Superseded snapshots live in [archive/](archive/official-spec-review-2026-05.md).

## Guides & Tool Adapters (`docs/guides/`)

- [Features](guides/FEATURES.md) ([한국어](guides/FEATURES.ko.md)) -- Overview of hooks, guards, skills, rules, and templates
- [Installation Guide](guides/INSTALLATION.md) ([한국어](guides/INSTALLATION.ko.md)) -- Global/project setup, profiles, and environment variables
- [Install Reference](install.md) -- Bootstrap, clean reinstall, and uninstall behavior
- [Repository Structure](guides/STRUCTURE.md) ([한국어](guides/STRUCTURE.ko.md)) -- Tool-neutral source and generated adapter layout
- [Use Cases & FAQ](guides/USE_CASES.md) ([한국어](guides/USE_CASES.ko.md)) -- Common workflows and team scenarios
- [Codex CLI Guide](guides/CODEX.md) -- Shared skills, instructions, and hook coverage on Codex

## Security, Policy & Contracts

- [Threat Model](THREAT_MODEL.md) -- Security threat categories and guard coverage boundaries
- [Sandbox & TLS](SANDBOX_TLS.md) -- OS sandbox behavior and compound command TLS caveats
- [Supply Chain Security](SUPPLY_CHAIN.md) -- Installer integrity, pins, and verification
- [Claude Docker Contract](CLAUDE_DOCKER_CONTRACT.md) -- Container integration boundary contract
- [Branching Strategy](branching-strategy.md) -- `main`, `develop`, and PR/release workflow
- [Content Language Policy](content-language-policy.md) -- Profile presets (`english`, `exclusive_bilingual`, etc.)
- [Memory Sync](MEMORY_SYNC.md) -- Cross-host memory sync protocol and operations
- [Memory Migration](MEMORY_MIGRATION.md) -- Memory sync migration steps
- [Memory Stabilization Checklist](MEMORY_STABILIZATION_CHECKLIST.md) -- Stabilization rollout checklist
- [Memory Trust Baseline](MEMORY_TRUST_BASELINE.md) -- Trust baseline definitions
- [Memory Trust Model](MEMORY_TRUST_MODEL.md) -- Threat/trust guarantees for synced memory
- [Memory Validation Spec](MEMORY_VALIDATION_SPEC.md) -- Schema and validation rules for memory records
- [SSH Commit Signing](SSH_COMMIT_SIGNING.md) -- SSH commit signing setup and verification
- [Distributed Batch Dispatch](distributed-batch-dispatch.md) -- Batch execution and dispatch architecture
- [Fleet Orchestrator](fleet-orchestrator.md) -- Multi-repo fleet coordination guide
- [Batch Drift Regression](batch-drift-regression.md) -- Benchmark evidence and drift checks
- [Official Spec Re-Review (2026-05-29)](official-spec-rereview-2026-05-29.md) -- Re-validation against current official Claude Code spec
- [Deep Audit (2026-05-29)](deep-audit-2026-05-29.md) -- Multi-agent adversarial audit and reconciliation log
- [README Policy](contributing/README_POLICY.md) -- Root landing-page structure and `readme_lint.py` rules
- [Hooks Ownership](hooks-ownership.md) -- Hook registration, lifecycle, and ownership boundaries
- [Skill Drift Contract](SKILL_DRIFT_CONTRACT.md) -- Mirror and skill drift invariants

## Skills, Rules & Token Optimization

- [Token Optimization](TOKEN_OPTIMIZATION.md) -- On-demand context loading and budget controls
- [Skill Token Report](SKILL_TOKEN_REPORT.md) -- Token footprint per skill and rule set
- [Tier 2 Benchmark Results](tier2-benchmark-results.md) -- Rule loading benchmark data
- [`.claudeignore` Migration](claudeignore-migration.md) -- Migration away from legacy ignore config
- [AD-SDLC Integration](ad-sdlc-integration.md) -- Consuming shared skills and rules from `claude_code_agent`
- [Custom Extensions](CUSTOM_EXTENSIONS.md) -- Extending skills, rules, and hooks
- [Plugin Build](PLUGIN_BUILD.md) -- Packaging the Claude Code plugin distributions
- [Plugin vs Global](plugin-vs-global.md) -- Feature and delivery comparison between plugin and global layers
- [Architecture Review: Skills & Rules](architecture-review-skills-rules.md) -- Structural review of skill/rule modularity
- [Emphasis Guide](emphasis-guide.md) -- Formatting and instruction weight guidelines
- [Loop Patterns](loop-patterns.md) -- Safe iterative loop classification in skills

## Design Notes (`docs/design/`)

- [Tool-Neutral Layout](design/tool-neutral-layout.md) -- Canonical shared sources vs Claude/Codex adapters
- [Permission Event Hooks](design/permission-event-hooks.md) -- Native vs custom guard boundary design
- [Monitors Migration](design/monitors-migration.md) -- Migration away from deprecated monitors
- [Command Optimization](design/command-optimization.md) -- Early command loading optimization design
- [Optimization Phases](design/optimization-phases.md) -- Multi-phase token optimization design
- [Optimization Discoveries](design/optimization-discoveries.md) -- Benchmark findings on module optimization
- [Module Priority](design/module-priority.md) -- Historical priority-loading exploration notes
- [Module Caching](design/module-caching.md) -- Historical caching exploration notes
- [Intelligent Prefetching](design/intelligent-prefetching.md) -- Historical prefetch exploration notes
