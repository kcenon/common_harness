# shared-skills.ps1
# The skills every coding agent can use (#1080). PowerShell counterpart of
# scripts/lib/shared-skills.sh, dot-sourced by
# scripts/lib/shared-instructions.ps1. The header of the .sh file says what
# goes where and how the scope of a skill is read.
#
# Needs install-manifest.ps1 dot-sourced and $env:MANIFEST_PATH set by the
# caller.

# The names of the shared skills of the scope: project skills are listed in
# core/skills/project-skills.txt; every other skill in core/skills/ is global.
function Get-SharedSkillNames {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [Parameter(Mandatory)][ValidateSet('global', 'project')][string]$Scope
    )
    $src = Join-Path $RepoDir 'core' 'skills'
    if (-not (Test-Path -LiteralPath $src -PathType Container)) { return @() }
    $listFile = Join-Path $RepoDir 'core' 'project-skills.txt'
    $projectSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    if (Test-Path -LiteralPath $listFile -PathType Leaf) {
        foreach ($line in (Get-Content -LiteralPath $listFile)) {
            $trimmed = $line.Trim()
            if ($trimmed -and -not $trimmed.StartsWith('#')) {
                [void]$projectSet.Add($trimmed)
            }
        }
    }
    $names = @()
    foreach ($dir in (Get-ChildItem -LiteralPath $src -Directory | Sort-Object Name)) {
        if (-not (Test-Path -LiteralPath (Join-Path $dir.FullName 'SKILL.md') -PathType Leaf)) { continue }
        $isProject = $projectSet.Contains($dir.Name)
        if (($Scope -eq 'project' -and $isProject) -or ($Scope -eq 'global' -and -not $isProject)) {
            $names += $dir.Name
        }
    }
    return $names
}

function Copy-ClaudeSkillsSource {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [Parameter(Mandatory)][ValidateSet('global', 'project')][string]$Scope,
        [Parameter(Mandatory)][string]$Destination
    )
    if (-not (Test-Path -LiteralPath $Destination -PathType Container)) {
        New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    }
    $coreSkills = Join-Path $RepoDir 'core' 'skills'
    $claudeSkills = Join-Path $RepoDir 'adapters' 'claude' 'skills'

    function Copy-OneSkill([string]$Name, [string]$TargetDir) {
        if (-not (Test-Path -LiteralPath $TargetDir -PathType Container)) {
            New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
        }
        Copy-Item -Path (Join-Path $coreSkills $Name '*') -Destination $TargetDir -Recurse -Force
        $openaiYaml = Join-Path $TargetDir 'agents' 'openai.yaml'
        if (Test-Path -LiteralPath $openaiYaml -PathType Leaf) {
            Remove-Item -LiteralPath $openaiYaml -Force
        }
        $agentsDir = Join-Path $TargetDir 'agents'
        if ((Test-Path -LiteralPath $agentsDir -PathType Container) -and (@(Get-ChildItem -LiteralPath $agentsDir).Count -eq 0)) {
            Remove-Item -LiteralPath $agentsDir -Force
        }
        $overlayDir = Join-Path $claudeSkills $Name
        if (Test-Path -LiteralPath $overlayDir -PathType Container) {
            foreach ($item in (Get-ChildItem -LiteralPath $overlayDir)) {
                $dstItem = Join-Path $TargetDir $item.Name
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

    if ($Scope -eq 'global') {
        $policyFile = Join-Path $RepoDir 'global' 'skills' '_policy.md'
        if (Test-Path -LiteralPath $policyFile -PathType Leaf) {
            Copy-Item -LiteralPath $policyFile -Destination (Join-Path $Destination '_policy.md') -Force
        }
        $sharedDir = Join-Path $RepoDir 'global' 'skills' '_internal' '_shared'
        if (Test-Path -LiteralPath $sharedDir -PathType Container) {
            $dstShared = Join-Path $Destination '_internal' '_shared'
            New-Item -ItemType Directory -Path $dstShared -Force | Out-Null
            Copy-Item -Path (Join-Path $sharedDir '*') -Destination $dstShared -Recurse -Force
        }
        foreach ($name in @(Get-SharedSkillNames -RepoDir $RepoDir -Scope global)) {
            Copy-OneSkill $name (Join-Path $Destination '_internal' $name)
        }
        if (Test-Path -LiteralPath $claudeSkills -PathType Container) {
            foreach ($dir in (Get-ChildItem -LiteralPath $claudeSkills -Directory | Sort-Object Name)) {
                if (-not (Test-Path -LiteralPath (Join-Path $dir.FullName 'SKILL.md') -PathType Leaf)) { continue }
                if (Test-Path -LiteralPath (Join-Path $coreSkills $dir.Name) -PathType Container) { continue }
                $dstSkill = Join-Path $Destination '_internal' $dir.Name
                New-Item -ItemType Directory -Path $dstSkill -Force | Out-Null
                Copy-Item -Path (Join-Path $dir.FullName '*') -Destination $dstSkill -Recurse -Force
            }
        }
    } else {
        foreach ($name in @(Get-SharedSkillNames -RepoDir $RepoDir -Scope project)) {
            Copy-OneSkill $name (Join-Path $Destination $name)
        }
    }
}

# Copies the shared skills of the scope through the caller's manifest. A
# checkout without core/skills/ installs nothing.
function Install-SharedSkills {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [Parameter(Mandatory)][ValidateSet('global', 'project')][string]$Scope,
        [Parameter(Mandatory)][string]$Destination,
        [Parameter(Mandatory)][string]$KeyPrefix,
        [Parameter(Mandatory)][string]$Label
    )
    $src = Join-Path $RepoDir 'core' 'skills'
    if (-not (Test-Path -LiteralPath $src -PathType Container)) { return }
    $names = @(Get-SharedSkillNames -RepoDir $RepoDir -Scope $Scope)
    foreach ($name in $names) {
        Copy-ManifestTree -SourceDir (Join-Path $src $name) -DestinationDir (Join-Path $Destination $name) -KeyPrefix "$KeyPrefix/$name"
    }
    Write-Host "  $Label installed ($($names.Count) shared skills)" -ForegroundColor Green
}
