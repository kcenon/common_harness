# Threat Model

**Status**: Active

This document records the security boundaries and residual risks of the
command guards and opt-in guard ask mode. The cross-machine memory sync threat
model was removed with the memory sync subsystem in #1129 and remains in git
history.

---

## Appendix A — Command Guards on Codex CLI

This appendix records, as [#1078](https://github.com/kcenon/common_harness/issues/1078)
asks, what the command guards cover when the optional Codex target is installed
([docs/guides/CODEX.md](guides/CODEX.md)).

| Point | On Codex CLI |
|-------|--------------|
| What is guarded | Calls of the `Bash` tool only. `apply_patch` and MCP tools pass unguarded, as `Edit` and `Write` are not covered by these guards on Claude Code either. |
| Which guards | `dangerous-command-guard` and `merge-gate-guard` on POSIX; on Windows also `bash-sensitive-read-guard` and `shell-env-secret-guard`. The rules and reasons are the core guards' own. |
| Verdict "ask" | Becomes a block whose reason says the user has to run the command: a Codex hook cannot ask, a JSON `ask` lets the command run, and an exit code 2 without a reason does not block (tool-neutral layout, facts X5 and X6). Allowing it instead would let through every command Claude Code stops to ask about. The cost is that such a command, when intended, has to be run by the user outside Codex. |
| Before trust | **No protection.** Codex runs a user hook only after it is trusted in `/hooks`, and `codex exec` skips an untrusted hook without a message. An installed target that was never trusted guards nothing. |
| After trust | Codex hashes the hook definition, not the guard scripts (read in the `0.172.0` source, not run). A changed guard script under `~/.codex/hooks/` runs without a new review. Whoever can write there can change what the guard allows; the manifest and `verify --codex` show such a change, Codex does not. |
| Secret reads (POSIX) | Not covered. On Claude Code the Bash sandbox read-deny covers them and the two read guards are Windows-only (#964); Codex has no counterpart of that deny list, so `cat ~/.ssh/id_ed25519` through Bash is not stopped on macOS or Linux. |
| Fail policy | Fail-closed: a missing guard, unreadable input or a guard without a verdict blocks with a reason. `merge-gate-guard` keeps its own fail-open on `gh` errors. |
| Decision log | Not written on Codex. |
| Command rules | `~/.codex/rules/default.rules` forbids two commands the guards also block: a recursive `rm` of `/` and `gh repo delete` (tool-neutral layout, facts X13 and X15). Codex applies a rule itself, with no hook and no trust step, so by the documentation these two stay blocked in the gap the "Before trust" row describes; no Codex session was run to confirm it, only `codex execpolicy check`. The rules add to the guards and do not replace them: a rule matches a word prefix only, so every other guard rule stays with the guards alone, and the rules never forbid what the guards allow. A user can edit the file, and Codex appends to it the commands the user allows, so the rules are as reliable as the user's own file; `verify` reports a shipped rule that is missing. |
| Config template | Written only where no `config.toml` exists: `workspace-write` sandbox, no network for sandboxed commands, approval on request, hooks on. An existing `config.toml` is kept as it is, whatever it allows. |

---

## Appendix B — Guard ask mode

This appendix records, as [#1094](https://github.com/kcenon/common_harness/issues/1094)
asks, what the opt-in guard ask mode removes and what stays
([HOOKS.md: Guard ask mode](../HOOKS.md#guard-ask-mode)). The mode is off
unless the installer is asked for it (`--guard-ask-mode resolve|auto`).

| Point | With the mode |
|-------|---------------|
| What it removes | **A person's review of the commands that `dangerous-command-guard` asks about.** In `resolve` mode, an ask with a remedy is refused with steps for the model; the model takes them and runs the command again, and nobody sees it: a dirty-tree `git reset --hard` after a stash, `--force-with-lease` instead of `--force`, an `rm` of the paths `git clean -n` or `find` listed, a command rewritten into a form the guard can inspect. With the `auto` profile, the asks without a remedy (recursive `rm` of `.`, `..`, `.git`, the repository top level or a path outside it or outside the session temp roots; `git stash drop` / `clear`; `git push --delete`; `gh ... delete`, `gh api -X DELETE`) and every command no guard refuses go to the auto mode classifier instead of the user. |
| What the remedies rely on | The existing rules: after the steps, the same command, or the safer one named, is allowed by them. A remedy does not widen a rule; a step the remedy names that a rule refuses is still refused. The changes a stash keeps stay in `git stash list` until a later `git stash drop`, which is itself an ask without a remedy. |
| What a model can still do | Delete the files it listed, stash and reset, push with a lease. These are the actions a person used to confirm; the mode takes the person out of the loop for them. |
| The classifier | A model, so it can allow a command a person would refuse. Run on Claude Code 2.1.335 with the `auto` profile: `git stash drop`, named by the user in the prompt, was allowed; the same command read from a file was blocked ("Auto mode classifier blocked action"). The `soft_deny` rules of the profile do not stop a command the user asks for in so many words. After 3 blocks in a row or 20 in a session, auto mode falls back to prompts. |
| What stays | `permissions.deny`; every guard deny and its reason (the deny corpus is checked in each mode); the sandbox and its read-deny; the secret-read rules; `disableBypassPermissionsMode`; the decision log (a refusal is `deny`, a deferred ask `defer`). No hook answers an ask with `allow`, and no `PermissionRequest` hook approves anything. Without `CLAUDE_GUARD_AUTO_PROFILE=1` the entries never defer: an allow rule such as `Bash(git stash:*)` would otherwise run a deferred command with no review at all, because without `classifyAllShell` it is not sent to the classifier (run). |
| Not covered | A user who removes `classifyAllShell` but keeps the marker reopens that path; `verify` compares hooks and permissions only and does not report it. `claude -p` without the mode refuses an ask (run), so an unattended session stalls as before. |
