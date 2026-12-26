# shared-rules.ps1
# The rules and reference documents every coding agent reads on demand
# (#1082). PowerShell counterpart of scripts/lib/shared-rules.sh, dot-sourced
# by scripts/lib/shared-instructions.ps1. The header of the .sh file says what
# goes where.
#
# Needs install-manifest.ps1 dot-sourced and $env:MANIFEST_PATH set by the
# caller.

# Copies core/rules/ through the caller's manifest. A checkout without
# core/rules/ installs nothing.
function Install-SharedRules {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [Parameter(Mandatory)][string]$Destination,
        [Parameter(Mandatory)][string]$KeyPrefix,
        [Parameter(Mandatory)][string]$Label
    )
    $src = Join-Path $RepoDir 'core' 'rules'
    if (-not (Test-Path -LiteralPath $src -PathType Container)) { return }
    Copy-ManifestTree -SourceDir $src -DestinationDir $Destination -KeyPrefix $KeyPrefix
    Write-Host "  $Label installed (rules and reference documents read on demand)" -ForegroundColor Green
}

# Builds the Claude Code rules tree in Destination from core/rules/ (excluding
# reference/) plus adapters/claude/rules/.
function Copy-ClaudeRulesSource {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [Parameter(Mandatory)][string]$Destination
    )
    if (-not (Test-Path -LiteralPath $Destination -PathType Container)) {
        New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    }
    $coreRules = Join-Path $RepoDir 'core' 'rules'
    if (Test-Path -LiteralPath $coreRules -PathType Container) {
        foreach ($item in (Get-ChildItem -LiteralPath $coreRules)) {
            if ($item.Name -eq 'reference') { continue }
            Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $Destination $item.Name) -Recurse -Force
        }
    }
    $claudeRules = Join-Path $RepoDir 'adapters' 'claude' 'rules'
    if (Test-Path -LiteralPath $claudeRules -PathType Container) {
        foreach ($item in (Get-ChildItem -LiteralPath $claudeRules)) {
            $dstItem = Join-Path $Destination $item.Name
            if ($item.PSIsContainer) {
                if (-not (Test-Path -LiteralPath $dstItem -PathType Container)) {
                    New-Item -ItemType Directory -Path $dstItem -Force | Out-Null
                }
                Copy-Item -Path (Join-Path $item.FullName '*') -Destination $dstItem -Recurse -Force
            } else {
                Copy-Item -LiteralPath $item.FullName -Destination $dstItem -Force
            }
        }
    }
}
