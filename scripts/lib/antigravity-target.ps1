# antigravity-target.ps1
# The Antigravity CLI (agy) adapter of scripts/install.ps1, bootstrap.ps1 and
# scripts/verify.ps1 (#1147), PowerShell counterpart of
# scripts/lib/antigravity-target.sh. Dot-sourced, not run. Chosen with -Tools
# (or INSTALL_TOOLS) naming antigravity or agy, or by detection. The shared
# tree under ~/.agents is installed by shared-instructions.ps1, not here.
# install.ps1 -Uninstall antigravity removes it again
# (Uninstall-AntigravityTarget).
#
# What it installs, under $env:ANTIGRAVITY_HOME (default ~/.gemini/config):
#   agents/<name>/agent.md       the agent roles, from adapters/antigravity/agents/
#   AGENTS.md                    the shared global instructions, rendered from
#                                core/instructions/global.md.tmpl
#   .install-manifest-agy.json   SHA-256 of each file above, for local-edit checks
#
# AGENTS.md is replaced only when it is the unedited file a previous run wrote;
# otherwise AGENTS.md.claude-config is written beside it with merge guidance.

$script:AntigravityTargetManifest = '.install-manifest-agy.json'
$script:AntigravityTargetMdAside = 'AGENTS.md.claude-config'

function Get-AntigravityTargetHome {
    if ($env:ANTIGRAVITY_HOME) { return $env:ANTIGRAVITY_HOME }
    return (Join-Path (Join-Path $HOME '.gemini') 'config')
}

function Write-AntigravityNote {
    param([string]$Message, [string]$Color = 'Blue')
    Write-Host "  $Message" -ForegroundColor $Color
}

function Set-AntigravityTargetOwnedFile {
    param(
        [Parameter(Mandatory)][string]$NewFile,
        [Parameter(Mandatory)][string]$AntigravityHome,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Aside
    )
    $dest = Join-Path $AntigravityHome $Name
    $newSha = Get-FileSha256 -Path $NewFile
    if (-not (Test-Path -LiteralPath $dest -PathType Leaf)) {
        Copy-Item -LiteralPath $NewFile -Destination $dest -Force
        Write-ManifestEntry -Key $Name -Sha $newSha
        Add-ManifestManagedKey -Key $Name
        return 'new'
    }
    $destSha = Get-FileSha256 -Path $dest
    $stored = Read-ManifestEntry -Key $Name
    if ($destSha -eq $newSha) {
        if ($stored -ne $newSha) { Write-ManifestEntry -Key $Name -Sha $newSha }
        Add-ManifestManagedKey -Key $Name
        return 'current'
    }
    if ($stored -and $destSha -eq $stored) {
        Copy-Item -LiteralPath $NewFile -Destination $dest -Force
        Write-ManifestEntry -Key $Name -Sha $newSha
        Add-ManifestManagedKey -Key $Name
        return 'updated'
    }
    if ($stored) { Add-ManifestManagedKey -Key $Name }
    $asideDest = Join-Path $AntigravityHome $Aside
    Copy-Item -LiteralPath $NewFile -Destination $asideDest -Force
    Write-ManifestEntry -Key $Aside -Sha $newSha
    Add-ManifestManagedKey -Key $Aside
    return 'aside'
}

function Install-AntigravityTargetAgentsMd {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [Parameter(Mandatory)][string]$AntigravityHome,
        [string]$ContentLanguage = 'english'
    )
    . (Join-Path $RepoDir 'scripts' 'lib' 'shared-instructions.ps1')
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "antigravity-md-$([guid]::NewGuid()).md"
    try {
        Invoke-SharedInstructionsRender -RepoDir $RepoDir -Scope global -Destination $tmp -ContentLanguage $ContentLanguage
        $size = (Get-Item -LiteralPath $tmp).Length
        $placed = Set-AntigravityTargetOwnedFile -NewFile $tmp -AntigravityHome $AntigravityHome -Name 'AGENTS.md' -Aside $script:AntigravityTargetMdAside
        return [pscustomobject]@{ Placed = $placed; Size = $size }
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

function Install-AntigravityTarget {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [string]$ContentLanguage = $(if ($env:CONTENT_LANGUAGE) { $env:CONTENT_LANGUAGE } else { 'english' })
    )

    $agyHome = Get-AntigravityTargetHome
    $agentsSrc = Join-Path $RepoDir 'adapters' 'antigravity' 'agents'
    if (-not (Test-Path -LiteralPath $agentsSrc -PathType Container)) {
        throw "Antigravity target: source missing ($agentsSrc)"
    }

    $prevManifest = $env:MANIFEST_PATH
    $prevKeys = $script:ManifestManagedKeys
    $env:MANIFEST_PATH = Join-Path $agyHome $script:AntigravityTargetManifest
    Reset-ManifestManagedKeys
    try {
        New-Item -ItemType Directory -Path $agyHome -Force | Out-Null
        Copy-ManifestTree -SourceDir $agentsSrc -DestinationDir (Join-Path $agyHome 'agents') -KeyPrefix 'agents'

        $mdPlaced = Install-AntigravityTargetAgentsMd -RepoDir $RepoDir -AntigravityHome $agyHome -ContentLanguage $ContentLanguage
        $null = Invoke-ManifestPruneTracked -Root $agyHome
    } finally {
        $env:MANIFEST_PATH = $prevManifest
        $script:ManifestManagedKeys = $prevKeys
    }

    Write-AntigravityNote "Antigravity agent roles installed in $(Join-Path $agyHome 'agents')" 'Green'
    $agentsMd = Join-Path $agyHome 'AGENTS.md'
    switch ($mdPlaced.Placed) {
        { $_ -in 'new', 'updated' } { Write-AntigravityNote "Antigravity AGENTS.md written: $agentsMd (shared instructions, $($mdPlaced.Size) bytes)" 'Green' }
        'current' { Write-AntigravityNote "Antigravity AGENTS.md already current: $agentsMd" }
        'aside' {
            Write-AntigravityNote 'Antigravity AGENTS.md kept: it was not written by this installer, or it was edited since.' 'Yellow'
            Write-AntigravityNote "  The shared instructions were written to $(Join-Path $agyHome $script:AntigravityTargetMdAside) instead." 'Yellow'
            Write-Host '  Antigravity CLI reads AGENTS.md: copy the parts you want from that file into it.'
        }
    }
}

function Compare-AntigravityTargetFile {
    param([string]$Src, [string]$Dst, [string]$Label, [hashtable]$Counts)
    if (-not (Test-Path -LiteralPath $Dst -PathType Leaf)) {
        Write-AntigravityNote "MISS: $Label" 'Yellow'
        $Counts.Miss++
        return
    }
    $a = ([System.IO.File]::ReadAllText($Src)).Replace("`r`n", "`n")
    $b = ([System.IO.File]::ReadAllText($Dst)).Replace("`r`n", "`n")
    if ($a -ceq $b) {
        Write-AntigravityNote "SYNC: $Label" 'Green'
        $Counts.Ok++
    } else {
        Write-AntigravityNote "DIFF: $Label" 'Red'
        $Counts.Diff++
    }
}

function Test-AntigravityTarget {
    param([Parameter(Mandatory)][string]$RepoDir)
    $agyHome = Get-AntigravityTargetHome
    $counts = @{ Ok = 0; Diff = 0; Miss = 0 }

    Write-AntigravityNote "Antigravity target: $agyHome"
    Get-ChildItem -LiteralPath (Join-Path $RepoDir 'adapters' 'antigravity' 'agents') -Filter 'agent.md' -File -Recurse | Sort-Object FullName | ForEach-Object {
        $role = $_.Directory.Name
        $rel = "$role/agent.md"
        Compare-AntigravityTargetFile $_.FullName (Join-Path $agyHome 'agents' $role 'agent.md') "antigravity agents/$rel" $counts
    }

    # Verify AGENTS.md
    $mdLabel = 'antigravity AGENTS.md (shared instructions)'
    $mdPath = Join-Path $agyHome 'AGENTS.md'
    $mdAside = Join-Path $agyHome $script:AntigravityTargetMdAside
    if (-not (Test-Path -LiteralPath $mdPath -PathType Leaf)) {
        Write-AntigravityNote "MISS: $mdLabel" 'Yellow'
        $counts.Miss++
    } else {
        . (Join-Path $RepoDir 'scripts' 'lib' 'shared-instructions.ps1')
        $actual = ([System.IO.File]::ReadAllText($mdPath)).Replace("`r`n", "`n")
        $matchedPolicy = $null
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "antigravity-verify-$([guid]::NewGuid()).md"
        try {
            foreach ($policy in (Get-AllPolicyValues)) {
                Invoke-SharedInstructionsRender -RepoDir $RepoDir -Scope global -Destination $tmp -ContentLanguage $policy
                $expected = ([System.IO.File]::ReadAllText($tmp)).Replace("`r`n", "`n")
                if ($actual -ceq $expected) {
                    $matchedPolicy = $policy
                    break
                }
            }
        } finally {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        }
        if ($matchedPolicy) {
            Write-AntigravityNote "SYNC: $mdLabel (rendered: $matchedPolicy)" 'Green'
            $counts.Ok++
        } elseif (Test-Path -LiteralPath $mdAside -PathType Leaf) {
            Write-AntigravityNote "DIFF: $mdLabel -- AGENTS.md is not the shared text; it is in $mdAside, which Antigravity CLI does not read" 'Red'
            $counts.Diff++
        } else {
            Write-AntigravityNote "DIFF: $mdLabel" 'Red'
            $counts.Diff++
        }
    }

    return $counts
}

function Uninstall-AntigravityTarget {
    $agyHome = Get-AntigravityTargetHome
    $manifestPath = Join-Path $agyHome $script:AntigravityTargetManifest
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        Write-AntigravityNote "Antigravity CLI: no install manifest in $agyHome, so nothing of this installer is there to remove."
        return
    }
    Write-AntigravityNote "Removing the Antigravity CLI adapter from $agyHome"
    $prevManifest = $env:MANIFEST_PATH
    $env:MANIFEST_PATH = $manifestPath
    try {
        $null = Invoke-ManifestRemoveTracked -Root $agyHome
    } finally {
        $env:MANIFEST_PATH = $prevManifest
    }
    Write-AntigravityNote "Left in place: any user-edited $(Join-Path $agyHome 'AGENTS.md'), hooks.json, config.json, ~/.agents/ and every other tool's files."
}
