# Prerequisites

This document lists the tools required to install and run common_harness and its hooks. Verify each tool before running `bootstrap.sh` or `scripts/install.sh`; the bootstrap script will refuse to continue if a required tool is missing.

## Quick Check

```bash
for cmd in jq gh git perl pwsh; do
    if command -v "$cmd" >/dev/null 2>&1; then
        printf '  %-6s OK (%s)\n' "$cmd" "$(command -v "$cmd")"
    else
        printf '  %-6s MISSING\n' "$cmd"
    fi
done
```

## Required Tools

| Tool | Min version | Why common_harness needs it |
|------|------------:|----------------------------|
| `git` | 2.30+ | Repository operations, hook installation, worktrees |
| `jq` | 1.6+ | JSON parsing in `adapters/claude/hooks/prune-permission-rules.sh` and installer settings merge |
| `gh` | 2.40+ | `/issue-work`, `/pr-work`, and `/release` skills shell out to `gh` for PR/issue lifecycle |
| `perl` | 5.20+ | `validate-hooks.yml` uses Perl regex |
| `bash` | 4.0+ | Repository scripts such as `scripts/validate-rule-frontmatter.sh` use `mapfile`; macOS ships bash 3.2, so install GNU bash via Homebrew or use the Linux runner |

## Optional Tools

| Tool | Min version | Used by |
|------|------------:|---------|
| `pwsh` (PowerShell) | 7.0+ | Windows hook scripts (`adapters/claude/hooks/*.ps1`); not needed on macOS/Linux unless you maintain the `.ps1` counterparts |
| `python3` | 3.8+ | Gemini/Antigravity target installers (`scripts/lib/{gemini,antigravity}-target.sh`), manifest helpers, `.full-suite-active` probe writer, `tests/scripts/*.py`, `scripts/spec_lint.py` |
| `shellcheck` | 0.7+ | Optional lint for `adapters/claude/hooks/*.sh`; required only if running `validate-hooks.yml` locally |
| `codex` (Codex CLI) | — | The Codex target (`scripts/install.sh --tools codex`); a `codex` found on the machine gets it by default |
| `gemini` (Gemini CLI) | — | The Gemini target (`scripts/install.sh --tools gemini`); a `gemini` found on the machine gets it by default |
| `agy` (Antigravity CLI) | — | The Antigravity target (`scripts/install.sh --tools antigravity` or `--tools agy`); an `agy` found on the machine gets it by default |

## Auto-installed by bootstrap

`bootstrap.sh` and `bootstrap.ps1` detect a missing Claude Code CLI and offer to run the official Anthropic native installer (`https://claude.ai/install.sh` or `claude.ai/install.ps1`) on user consent. This places `claude` under `~/.local/bin/` (POSIX) or the equivalent user path (Windows) and supports background auto-update. If you decline at the prompt, install manually before running hook-dependent skills.

| Tool | How it is installed | Why common_harness needs it |
|------|---------------------|----------------------------|
| `claude` (Claude Code CLI) | Native installer via `bootstrap.{sh,ps1}` (consent prompt) or manual `curl -fsSL https://claude.ai/install.sh \| bash` | Batch scripts (`/issue-work`, `/pr-work`, `/release`) and the `claude --version` probe rely on the binary being on `PATH` |

## Install Commands by Platform

### macOS (Homebrew)

```bash
# Required
brew install git jq gh perl bash

# Optional
brew install --cask powershell        # pwsh
brew install python3 shellcheck coreutils
```

### Debian / Ubuntu (apt)

```bash
# Required
sudo apt-get update
sudo apt-get install -y git jq perl bash
# gh: install from official repo (see https://github.com/cli/cli/blob/trunk/docs/install_linux.md)
type -p curl >/dev/null || sudo apt-get install -y curl
curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
    | sudo dd of=/usr/share/keyrings/githubcli-archive-keyring.gpg \
&& sudo chmod go+r /usr/share/keyrings/githubcli-archive-keyring.gpg \
&& echo "deb [arch=$(dpkg --print-architecture) signed-by=/usr/share/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
    | sudo tee /etc/apt/sources.list.d/github-cli.list >/dev/null \
&& sudo apt-get update \
&& sudo apt-get install -y gh

# Optional
sudo apt-get install -y python3 shellcheck
# pwsh: see https://learn.microsoft.com/powershell/scripting/install/install-ubuntu
```

### RHEL / Fedora / CentOS (yum/dnf)

```bash
# Required
sudo dnf install -y git jq perl bash
sudo dnf install -y 'dnf-command(config-manager)'
sudo dnf config-manager --add-repo https://cli.github.com/packages/rpm/gh-cli.repo
sudo dnf install -y gh

# Optional
sudo dnf install -y python3 ShellCheck
# pwsh: see https://learn.microsoft.com/powershell/scripting/install/install-rhel
```

### Windows (winget — preferred)

```powershell
# Required
winget install --id Git.Git -e
winget install --id jqlang.jq -e
winget install --id GitHub.cli -e
winget install --id StrawberryPerl.StrawberryPerl -e
winget install --id Microsoft.PowerShell -e         # pwsh

# Optional
winget install --id Python.Python.3.12 -e
```

### Windows (Chocolatey — alternative)

```powershell
choco install git jq gh strawberryperl powershell-core
choco install python3 shellcheck
```

## Per-Hook Tool Map

The table below shows which hook needs which tool, so an operator can decide whether a missing tool is critical for their workflow.

| Hook | Required tool(s) | Behavior if missing |
|------|------------------|---------------------|
| `prune-permission-rules.sh` | `jq` | Silent no-op; `settings.local.json` is left untouched |

## Verifying After Install

After installing the prerequisites, run the installer for your platform:

```bash
bash bootstrap.sh         # refuses to continue if any required tool is missing
bash scripts/install.sh   # installs hooks; check the result with `scripts/verify.sh`
```

```powershell
pwsh -File .\bootstrap.ps1
pwsh -File .\scripts\install.ps1
```

For unattended verification, pre-select answers instead of relying on
interactive prompts:

```bash
INSTALL_TYPE=3 bash bootstrap.sh
```

```powershell
$env:INSTALL_TYPE = '3'; pwsh -File .\bootstrap.ps1
$env:FORCE_MODE = '1'; pwsh -File .\bootstrap.ps1
```

If `bootstrap.sh` reports a missing tool, install it from the table above and re-run. The list is intentionally short so a fresh contributor can be productive in under five minutes.
