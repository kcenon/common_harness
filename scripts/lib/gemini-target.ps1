# gemini-target.ps1
# The Gemini CLI adapter of scripts/install.ps1, bootstrap.ps1 and
# scripts/verify.ps1 (#1124), PowerShell counterpart of
# scripts/lib/gemini-target.sh. Dot-sourced, not run. Chosen with -Tools (or
# INSTALL_TOOLS) naming gemini, or by detection. The shared tree under
# ~/.agents is installed by shared-instructions.ps1, not here.
# install.ps1 -Uninstall gemini removes it again (Uninstall-GeminiTarget).
#
# What it installs, under $env:GEMINI_HOME (default ~/.gemini):
#   agents/*.md             the agent roles, from adapters/gemini/agents/
#   settings.json           context.fileName configuration
#   GEMINI.md               the shared global instructions, rendered from
#                           core/instructions/global.md.tmpl
#   .install-manifest.json  SHA-256 of each file above, for local-edit checks
#
# settings.json is auto-merged non-destructively when an existing user file is
# a valid JSON object (preserving all existing keys and hooks, ensuring
# context.fileName includes AGENTS.md and GEMINI.md, and stripping any legacy
# common-harness-guards BeforeTool entry left by an earlier install).

$script:GeminiTargetSettingsAside = 'settings.json.claude-config'
$script:GeminiTargetMdAside = 'GEMINI.md.claude-config'

function Get-GeminiTargetHome {
    if ($env:GEMINI_HOME) { return $env:GEMINI_HOME }
    return (Join-Path $HOME '.gemini')
}

function Write-GeminiNote {
    param([string]$Message, [string]$Color = 'Blue')
    Write-Host "  $Message" -ForegroundColor $Color
}

function New-GeminiTargetSettingsJson {
    $doc = [ordered]@{
        context = [ordered]@{
            fileName = @('AGENTS.md', 'GEMINI.md')
        }
    }
    return ($doc | ConvertTo-Json -Depth 8)
}

function Set-GeminiTargetOwnedFile {
    param(
        [Parameter(Mandatory)][string]$NewFile,
        [Parameter(Mandatory)][string]$GeminiHome,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Aside
    )
    $dest = Join-Path $GeminiHome $Name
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
    $asideDest = Join-Path $GeminiHome $Aside
    Copy-Item -LiteralPath $NewFile -Destination $asideDest -Force
    Write-ManifestEntry -Key $Aside -Sha $newSha
    Add-ManifestManagedKey -Key $Aside
    return 'aside'
}

function Test-GeminiLegacyHookEntry {
    param($Entry)
    if (-not ($Entry -is [System.Collections.IDictionary])) { return $false }
    if ($Entry['name'] -eq 'common-harness-guards') { return $true }
    $cmd = $Entry['command']
    return (($cmd -is [string]) -and ($cmd.Contains('before-tool.sh') -or $cmd.Contains('before-tool.ps1')))
}

function Merge-GeminiTargetSettings {
    param(
        [Parameter(Mandatory)][string]$ExistingPath
    )
    try {
        $raw = Get-Content -LiteralPath $ExistingPath -Raw -ErrorAction Stop
        $doc = $raw | ConvertFrom-Json -AsHashtable -ErrorAction Stop
    } catch {
        return 'invalid'
    }
    if ($null -eq $doc -or -not ($doc -is [System.Collections.IDictionary])) {
        return 'invalid'
    }

    $changed = $false
    $hasContext = $false
    if ($doc.Contains('context') -and ($doc['context'] -is [System.Collections.IDictionary]) -and
        $doc['context'].Contains('fileName') -and ($doc['context']['fileName'] -is [System.Collections.IEnumerable]) -and
        -not ($doc['context']['fileName'] -is [string])) {
        $existingFiles = @($doc['context']['fileName'])
        if (($existingFiles -contains 'AGENTS.md') -and ($existingFiles -contains 'GEMINI.md')) {
            $hasContext = $true
        }
    }

    if (-not $hasContext) {
        $changed = $true
        if (-not $doc.Contains('context') -or -not ($doc['context'] -is [System.Collections.IDictionary])) {
            $doc['context'] = [ordered]@{}
        }
        $fileList = [System.Collections.Generic.List[object]]::new()
        if ($doc['context'].Contains('fileName')) {
            $fn = $doc['context']['fileName']
            if ($fn -is [string]) {
                $fileList.Add($fn)
            } elseif ($fn -is [System.Collections.IEnumerable]) {
                foreach ($item in $fn) { $fileList.Add($item) }
            }
        }
        foreach ($req in @('AGENTS.md', 'GEMINI.md')) {
            if (-not ($fileList -contains $req)) {
                $fileList.Add($req)
            }
        }
        $doc['context']['fileName'] = @($fileList.ToArray())
    }

    if ($doc.Contains('hooks') -and ($doc['hooks'] -is [System.Collections.IDictionary]) -and
        $doc['hooks'].Contains('BeforeTool') -and ($doc['hooks']['BeforeTool'] -is [System.Collections.IEnumerable]) -and
        -not ($doc['hooks']['BeforeTool'] -is [string])) {
        $newGroups = [System.Collections.Generic.List[object]]::new()
        $btChanged = $false
        foreach ($group in $doc['hooks']['BeforeTool']) {
            if ($group -is [System.Collections.IDictionary] -and $group.Contains('hooks') -and
                ($group['hooks'] -is [System.Collections.IEnumerable]) -and -not ($group['hooks'] -is [string])) {
                $kept = [System.Collections.Generic.List[object]]::new()
                $origCount = 0
                foreach ($h in $group['hooks']) {
                    $origCount++
                    if (-not (Test-GeminiLegacyHookEntry $h)) {
                        $kept.Add($h)
                    }
                }
                if ($kept.Count -ne $origCount) {
                    $btChanged = $true
                    if ($kept.Count -gt 0) {
                        $groupCopy = [ordered]@{}
                        foreach ($k in $group.Keys) { $groupCopy[$k] = $group[$k] }
                        $groupCopy['hooks'] = @($kept.ToArray())
                        $newGroups.Add($groupCopy)
                    }
                } else {
                    $newGroups.Add($group)
                }
            } else {
                $newGroups.Add($group)
            }
        }
        if ($btChanged) {
            $changed = $true
            if ($newGroups.Count -gt 0) {
                $doc['hooks']['BeforeTool'] = @($newGroups.ToArray())
            } else {
                $doc['hooks'].Remove('BeforeTool')
            }
            if ($doc['hooks'].Count -eq 0) {
                $doc.Remove('hooks')
            }
        }
    }

    if (-not $changed) {
        return 'current'
    }

    $tmp = Join-Path (Split-Path -Parent $ExistingPath) ".settings.json.tmp.$([guid]::NewGuid())"
    try {
        $json = $doc | ConvertTo-Json -Depth 16
        $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
        [System.IO.File]::WriteAllText($tmp, $json + "`n", $utf8NoBom)
        Move-Item -LiteralPath $tmp -Destination $ExistingPath -Force
    } catch {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        throw
    }
    return 'merged'
}

function Set-GeminiTargetSettingsFile {
    param(
        [Parameter(Mandatory)][string]$NewFile,
        [Parameter(Mandatory)][string]$GeminiHome
    )
    $name = 'settings.json'
    $aside = $script:GeminiTargetSettingsAside
    $dest = Join-Path $GeminiHome $name
    $newSha = Get-FileSha256 -Path $NewFile
    if (-not (Test-Path -LiteralPath $dest -PathType Leaf)) {
        Copy-Item -LiteralPath $NewFile -Destination $dest -Force
        Write-ManifestEntry -Key $name -Sha $newSha
        Add-ManifestManagedKey -Key $name
        return 'new'
    }
    $destSha = Get-FileSha256 -Path $dest
    $stored = Read-ManifestEntry -Key $name
    if ($destSha -eq $newSha) {
        if ($stored -ne $newSha) { Write-ManifestEntry -Key $name -Sha $newSha }
        Add-ManifestManagedKey -Key $name
        return 'current'
    }
    if ($stored -and $destSha -eq $stored) {
        Copy-Item -LiteralPath $NewFile -Destination $dest -Force
        Write-ManifestEntry -Key $name -Sha $newSha
        Add-ManifestManagedKey -Key $name
        return 'updated'
    }
    if ($stored) { Add-ManifestManagedKey -Key $name }
    $mergeResult = Merge-GeminiTargetSettings -ExistingPath $dest
    if ($mergeResult -eq 'merged' -or $mergeResult -eq 'current') {
        $asideDest = Join-Path $GeminiHome $aside
        if (Test-Path -LiteralPath $asideDest -PathType Leaf) {
            Remove-Item -LiteralPath $asideDest -Force -ErrorAction SilentlyContinue
        }
        return $mergeResult
    }
    $asideDest = Join-Path $GeminiHome $aside
    Copy-Item -LiteralPath $NewFile -Destination $asideDest -Force
    Write-ManifestEntry -Key $aside -Sha $newSha
    Add-ManifestManagedKey -Key $aside
    return 'aside'
}

function Install-GeminiTargetGeminiMd {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [Parameter(Mandatory)][string]$GeminiHome,
        [string]$ContentLanguage = 'english'
    )
    . (Join-Path $RepoDir 'scripts' 'lib' 'shared-instructions.ps1')
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "gemini-md-$([guid]::NewGuid()).md"
    try {
        Invoke-SharedInstructionsRender -RepoDir $RepoDir -Scope global -Destination $tmp -ContentLanguage $ContentLanguage
        $size = (Get-Item -LiteralPath $tmp).Length
        $placed = Set-GeminiTargetOwnedFile -NewFile $tmp -GeminiHome $GeminiHome -Name 'GEMINI.md' -Aside $script:GeminiTargetMdAside
        return [pscustomobject]@{ Placed = $placed; Size = $size }
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}

function Install-GeminiTarget {
    param(
        [Parameter(Mandatory)][string]$RepoDir,
        [string]$ContentLanguage = $(if ($env:CONTENT_LANGUAGE) { $env:CONTENT_LANGUAGE } else { 'english' })
    )

    $geminiHome = Get-GeminiTargetHome
    $agentsSrc = Join-Path $RepoDir 'adapters' 'gemini' 'agents'
    if (-not (Test-Path -LiteralPath $agentsSrc -PathType Container)) {
        throw "Gemini target: source missing ($agentsSrc)"
    }

    $prevManifest = $env:MANIFEST_PATH
    $prevKeys = $script:ManifestManagedKeys
    $env:MANIFEST_PATH = Join-Path $geminiHome '.install-manifest.json'
    Reset-ManifestManagedKeys
    try {
        New-Item -ItemType Directory -Path $geminiHome -Force | Out-Null
        Copy-ManifestFiles -SourceDir $agentsSrc -DestinationDir (Join-Path $geminiHome 'agents') -KeyPrefix 'agents' -Filters @('*.md')

        $newJson = Join-Path ([System.IO.Path]::GetTempPath()) "gemini-settings-$([guid]::NewGuid()).json"
        try {
            $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
            [System.IO.File]::WriteAllText($newJson, (New-GeminiTargetSettingsJson) + "`n", $utf8NoBom)
            $placed = Set-GeminiTargetSettingsFile -NewFile $newJson -GeminiHome $geminiHome
        } finally {
            Remove-Item -LiteralPath $newJson -Force -ErrorAction SilentlyContinue
        }
        $mdPlaced = Install-GeminiTargetGeminiMd -RepoDir $RepoDir -GeminiHome $geminiHome -ContentLanguage $ContentLanguage
        $null = Invoke-ManifestPruneTracked -Root $geminiHome
    } finally {
        $env:MANIFEST_PATH = $prevManifest
        $script:ManifestManagedKeys = $prevKeys
    }

    Write-GeminiNote "Gemini agent roles installed in $(Join-Path $geminiHome 'agents')" 'Green'
    switch ($placed) {
        'new'     { Write-GeminiNote "Gemini settings.json written: $(Join-Path $geminiHome 'settings.json')" 'Green' }
        'updated' { Write-GeminiNote "Gemini settings.json updated: $(Join-Path $geminiHome 'settings.json')" 'Green' }
        'merged'  { Write-GeminiNote "Gemini settings.json merged: $(Join-Path $geminiHome 'settings.json') (existing keys preserved)" 'Green' }
        'current' { Write-GeminiNote "Gemini settings.json already current: $(Join-Path $geminiHome 'settings.json')" }
        'aside' {
            Write-GeminiNote 'Gemini settings.json kept: it is not a valid JSON object.' 'Yellow'
            Write-GeminiNote "  The configuration was written to $(Join-Path $geminiHome $script:GeminiTargetSettingsAside) instead." 'Yellow'
            Write-Host "  Fix the JSON syntax in $(Join-Path $geminiHome 'settings.json') and re-run, or merge"
            Write-Host "  context.fileName from $(Join-Path $geminiHome $script:GeminiTargetSettingsAside)."
        }
    }
    $geminiMd = Join-Path $geminiHome 'GEMINI.md'
    switch ($mdPlaced.Placed) {
        { $_ -in 'new', 'updated' } { Write-GeminiNote "Gemini GEMINI.md written: $geminiMd (shared instructions, $($mdPlaced.Size) bytes)" 'Green' }
        'current' { Write-GeminiNote "Gemini GEMINI.md already current: $geminiMd" }
        'aside' {
            Write-GeminiNote 'Gemini GEMINI.md kept: it was not written by this installer, or it was edited since.' 'Yellow'
            Write-GeminiNote "  The shared instructions were written to $(Join-Path $geminiHome $script:GeminiTargetMdAside) instead." 'Yellow'
            Write-Host '  Gemini CLI reads GEMINI.md: copy the parts you want from that file into it.'
        }
    }
}

function Compare-GeminiTargetFile {
    param([string]$Src, [string]$Dst, [string]$Label, [hashtable]$Counts)
    if (-not (Test-Path -LiteralPath $Dst -PathType Leaf)) {
        Write-GeminiNote "MISS: $Label" 'Yellow'
        $Counts.Miss++
        return
    }
    $a = ([System.IO.File]::ReadAllText($Src)).Replace("`r`n", "`n")
    $b = ([System.IO.File]::ReadAllText($Dst)).Replace("`r`n", "`n")
    if ($a -ceq $b) {
        Write-GeminiNote "SYNC: $Label" 'Green'
        $Counts.Ok++
    } else {
        Write-GeminiNote "DIFF: $Label" 'Red'
        $Counts.Diff++
    }
}

function Test-GeminiTarget {
    param([Parameter(Mandatory)][string]$RepoDir)
    $geminiHome = Get-GeminiTargetHome
    $counts = @{ Ok = 0; Diff = 0; Miss = 0 }

    Write-GeminiNote "Gemini target: $geminiHome"
    Get-ChildItem -LiteralPath (Join-Path $RepoDir 'adapters' 'gemini' 'agents') -Filter '*.md' -File | Sort-Object Name | ForEach-Object {
        Compare-GeminiTargetFile $_.FullName (Join-Path $geminiHome 'agents' $_.Name) "gemini agents/$($_.Name)" $counts
    }

    # Verify settings.json context.fileName and absence of legacy BeforeTool guard hook
    $settingsPath = Join-Path $geminiHome 'settings.json'
    $asidePath = Join-Path $geminiHome $script:GeminiTargetSettingsAside
    $regLabel = 'gemini settings.json (context.fileName)'
    if (-not (Test-Path -LiteralPath $settingsPath -PathType Leaf)) {
        if (Test-Path -LiteralPath $asidePath -PathType Leaf) {
            Write-GeminiNote "DIFF: $regLabel -- configuration is in $asidePath, not settings.json" 'Red'
            $counts.Diff++
        } else {
            Write-GeminiNote "MISS: $regLabel" 'Yellow'
            $counts.Miss++
        }
    } else {
        $hasContext = $false
        $hasLegacy = $false
        $parsedOk = $false
        try {
            $parsed = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json -AsHashtable -ErrorAction Stop
            if ($parsed -is [System.Collections.IDictionary]) {
                $parsedOk = $true
                if ($parsed.Contains('context') -and ($parsed['context'] -is [System.Collections.IDictionary]) -and
                    $parsed['context'].Contains('fileName') -and ($parsed['context']['fileName'] -is [System.Collections.IEnumerable]) -and
                    -not ($parsed['context']['fileName'] -is [string])) {
                    $fn = @($parsed['context']['fileName'])
                    if (($fn -contains 'AGENTS.md') -and ($fn -contains 'GEMINI.md')) {
                        $hasContext = $true
                    }
                }
                if ($parsed.Contains('hooks') -and ($parsed['hooks'] -is [System.Collections.IDictionary]) -and
                    $parsed['hooks'].Contains('BeforeTool') -and ($parsed['hooks']['BeforeTool'] -is [System.Collections.IEnumerable]) -and
                    -not ($parsed['hooks']['BeforeTool'] -is [string])) {
                    foreach ($group in $parsed['hooks']['BeforeTool']) {
                        if ($group -is [System.Collections.IDictionary] -and $group.Contains('hooks') -and
                            ($group['hooks'] -is [System.Collections.IEnumerable]) -and -not ($group['hooks'] -is [string])) {
                            foreach ($h in $group['hooks']) {
                                if (Test-GeminiLegacyHookEntry $h) {
                                    $hasLegacy = $true
                                    break
                                }
                            }
                        }
                        if ($hasLegacy) { break }
                    }
                }
            }
        } catch { }
        if ($hasLegacy) {
            Write-GeminiNote "DIFF: $regLabel -- settings.json still registers removed before-tool hook; re-run install to clean it up" 'Red'
            $counts.Diff++
        } elseif ($parsedOk -and $hasContext) {
            Write-GeminiNote "SYNC: $regLabel" 'Green'
            $counts.Ok++
        } elseif (Test-Path -LiteralPath $asidePath -PathType Leaf) {
            Write-GeminiNote "DIFF: $regLabel -- not configured in settings.json; merge $asidePath into it (docs/guides/GEMINI.md)" 'Red'
            $counts.Diff++
        } else {
            Write-GeminiNote "DIFF: $regLabel -- missing context.fileName (AGENTS.md, GEMINI.md)" 'Red'
            $counts.Diff++
        }
    }

    # Verify GEMINI.md
    $mdLabel = 'gemini GEMINI.md (shared instructions)'
    $mdPath = Join-Path $geminiHome 'GEMINI.md'
    $mdAside = Join-Path $geminiHome $script:GeminiTargetMdAside
    if (-not (Test-Path -LiteralPath $mdPath -PathType Leaf)) {
        Write-GeminiNote "MISS: $mdLabel" 'Yellow'
        $counts.Miss++
    } else {
        . (Join-Path $RepoDir 'scripts' 'lib' 'shared-instructions.ps1')
        $actual = ([System.IO.File]::ReadAllText($mdPath)).Replace("`r`n", "`n")
        $matchedPolicy = $null
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) "gemini-verify-$([guid]::NewGuid()).md"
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
            Write-GeminiNote "SYNC: $mdLabel (rendered: $matchedPolicy)" 'Green'
            $counts.Ok++
        } elseif (Test-Path -LiteralPath $mdAside -PathType Leaf) {
            Write-GeminiNote "DIFF: $mdLabel -- GEMINI.md is not the shared text; it is in $mdAside, which Gemini CLI does not read" 'Red'
            $counts.Diff++
        } else {
            Write-GeminiNote "DIFF: $mdLabel" 'Red'
            $counts.Diff++
        }
    }

    return $counts
}

function Uninstall-GeminiTarget {
    $geminiHome = Get-GeminiTargetHome
    $manifestPath = Join-Path $geminiHome '.install-manifest.json'
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        Write-GeminiNote "Gemini CLI: no install manifest in $geminiHome, so nothing of this installer is there to remove."
        return
    }
    Write-GeminiNote "Removing the Gemini CLI adapter from $geminiHome"
    $prevManifest = $env:MANIFEST_PATH
    $env:MANIFEST_PATH = $manifestPath
    try {
        $null = Invoke-ManifestRemoveTracked -Root $geminiHome
    } finally {
        $env:MANIFEST_PATH = $prevManifest
    }
    $settingsPath = Join-Path $geminiHome 'settings.json'
    if ((Test-Path -LiteralPath $settingsPath -PathType Leaf) -and
        ([System.IO.File]::ReadAllText($settingsPath) -match 'before-tool\.(sh|ps1)|common-harness-guards')) {
        Write-GeminiNote "$settingsPath still references removed before-tool hook; remove that BeforeTool group by hand." 'Yellow'
    }
    Write-GeminiNote "Left in place: any user-edited $settingsPath or $(Join-Path $geminiHome 'GEMINI.md'), ~/.agents/ and every other tool's files."
}
