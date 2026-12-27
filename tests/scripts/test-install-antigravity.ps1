# test-install-antigravity.ps1
# The Antigravity CLI (agy) target of scripts/install.ps1 and scripts/verify.ps1
# (#1147), in a scratch HOME: what it installs (-Tools antigravity and agy
# alias), what it leaves alone (~/.claude, ~/.codex, ~/.gemini/settings.json,
# hooks.json, config.json, user AGENTS.md), coexistence with gemini, what
# verify reports, and uninstall.
#
# Run: pwsh -NoProfile -File tests/scripts/test-install-antigravity.ps1

#Requires -Version 7.0
$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent (Split-Path -Parent $ScriptDir)
$Pwsh = (Get-Process -Id $PID).Path

$script:Pass = 0
$script:Fail = 0
function Pass($msg) { $script:Pass++; Write-Host "  PASS: $msg" }
function Fail($msg) { $script:Fail++; Write-Host "  FAIL: $msg" }
function Check($cond, $msg) { if ($cond) { Pass $msg } else { Fail $msg } }

$work = Join-Path ([System.IO.Path]::GetTempPath()) "install-antigravity-ps-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $work -Force | Out-Null
$sep = [System.IO.Path]::PathSeparator
$savedPath = $env:PATH
$cleanPath = @($savedPath -split [regex]::Escape([string]$sep) | Where-Object {
    $_ -and -not (Get-ChildItem -LiteralPath $_ -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -in 'claude', 'codex', 'gemini', 'agy' })
}) -join $sep

function New-Home($name) {
    $h = Join-Path $work "$name home"
    New-Item -ItemType Directory -Path $h -Force | Out-Null
    return $h
}

function Invoke-RepoScript($homeDir, $scriptName, $scriptArgs) {
    $saved = @{}
    $set = @{
        HOME = $homeDir; USERPROFILE = $homeDir; PATH = $cleanPath
        ANTIGRAVITY_HOME = $null; GEMINI_HOME = $null; CODEX_HOME = $null; INSTALL_TOOLS = $null
        AGENT_LANGUAGE = 'english'; CONTENT_LANGUAGE = 'english'; CREATE_LOCAL = 'n'
    }
    foreach ($k in $set.Keys) {
        $saved[$k] = [Environment]::GetEnvironmentVariable($k)
        [Environment]::SetEnvironmentVariable($k, $set[$k])
    }
    try {
        $out = & $Pwsh -NoProfile -File (Join-Path $RepoRoot 'scripts' $scriptName) @scriptArgs 2>&1 | Out-String
        return @{ Code = $LASTEXITCODE; Out = $out }
    } finally {
        foreach ($k in $set.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
    }
}

try {
    Write-Host '=== install.ps1 -Tools antigravity ==='
    $h = New-Home 'only'
    $r = Invoke-RepoScript $h 'install.ps1' @('-Tools', 'antigravity')
    Check ($r.Code -eq 0) 'antigravity-only install exits 0'
    if ($r.Code -ne 0) { Write-Host $r.Out }

    $agy = Join-Path $h '.gemini' 'config'
    Check (-not (Test-Path (Join-Path $h '.claude')) -and -not (Test-Path (Join-Path $h '.codex'))) 'antigravity-only install creates nothing under ~/.claude or ~/.codex'
    Check (-not (Test-Path (Join-Path $h '.gemini' 'settings.json')) -and
           -not (Test-Path (Join-Path $h '.gemini' 'GEMINI.md')) -and
           -not (Test-Path (Join-Path $h '.gemini' '.install-manifest.json'))) 'antigravity-only install creates no Gemini settings.json or GEMINI.md'
    Check ((Test-Path (Join-Path $agy 'agents' 'code-reviewer' 'agent.md')) -and
           (Test-Path (Join-Path $agy 'agents' 'analyst' 'agent.md')) -and
           (Test-Path (Join-Path $agy 'AGENTS.md')) -and
           (Test-Path (Join-Path $agy '.install-manifest-agy.json')) -and
           -not (Test-Path (Join-Path $agy 'hooks.json'))) 'agents, AGENTS.md and .install-manifest-agy.json are installed without hooks.json'
    Check ((Test-Path (Join-Path $h '.agents' 'instructions.md')) -and
           (Test-Path (Join-Path $h '.agents' 'skills' 'ci-fix' 'SKILL.md'))) 'shared tree is installed under ~/.agents'

    $v = Invoke-RepoScript $h 'verify.ps1' @('-Tools', 'antigravity')
    Check ($v.Code -eq 0) 'verify.ps1 -Tools antigravity passes a fresh install'
    if ($v.Code -ne 0) { Write-Host $v.Out }

    Add-Content -LiteralPath (Join-Path $agy 'agents' 'code-reviewer' 'agent.md') -Value "`n# local edit"
    $v2 = Invoke-RepoScript $h 'verify.ps1' @('-Tools', 'antigravity')
    Check ($v2.Code -eq 1 -and $v2.Out -match 'DIFF: antigravity agents/code-reviewer/agent\.md') 'verify fails on a changed agent role and names it'
    Copy-Item -LiteralPath (Join-Path $RepoRoot 'adapters' 'antigravity' 'agents' 'code-reviewer' 'agent.md') -Destination (Join-Path $agy 'agents' 'code-reviewer' 'agent.md') -Force

    Write-Host ''
    Write-Host '=== agy alias and manifest auto-detection ==='
    $ha = New-Home 'alias'
    $ra = Invoke-RepoScript $ha 'install.ps1' @('-Tools', 'agy')
    $agya = Join-Path $ha '.gemini' 'config'
    Check ($ra.Code -eq 0 -and $ra.Out -match 'Tools: antigravity' -and
           (Test-Path (Join-Path $agya 'AGENTS.md')) -and
           (Test-Path (Join-Path $agya '.install-manifest-agy.json'))) '-Tools agy alias normalizes to antigravity'
    $va = Invoke-RepoScript $ha 'verify.ps1' @('-Tools', 'agy')
    Check ($va.Code -eq 0) 'verify.ps1 -Tools agy passes'
    $vad = Invoke-RepoScript $ha 'verify.ps1' @()
    Check ($vad.Code -eq 0 -and $vad.Out -match 'Tools: antigravity') 'verify.ps1 without -Tools auto-detects antigravity manifest'

    Write-Host ''
    Write-Host '=== AGENTS.md, hooks.json and config.json preservation ==='
    $h2 = New-Home 'own'
    $agy2 = Join-Path $h2 '.gemini' 'config'
    New-Item -ItemType Directory -Path $agy2 -Force | Out-Null
    $hooksContent = '{"PreToolUse":[{"matcher":"run_command","hooks":[{"type":"command","command":"echo user"}]}]}'
    $configContent = '{"theme":"user-dark","custom":42}'
    [System.IO.File]::WriteAllText((Join-Path $agy2 'AGENTS.md'), '# My Antigravity rules')
    [System.IO.File]::WriteAllText((Join-Path $agy2 'hooks.json'), $hooksContent)
    [System.IO.File]::WriteAllText((Join-Path $agy2 'config.json'), $configContent)
    $r2 = Invoke-RepoScript $h2 'install.ps1' @('-Tools', 'antigravity')
    Check ($r2.Code -eq 0) 'install with existing user files exits 0'
    Check (((Get-Content -LiteralPath (Join-Path $agy2 'AGENTS.md') -Raw) -eq '# My Antigravity rules') -and
           (Test-Path (Join-Path $agy2 'AGENTS.md.claude-config'))) 'user AGENTS.md is kept and aside copy is written'
    Check (((Get-Content -LiteralPath (Join-Path $agy2 'hooks.json') -Raw) -eq $hooksContent) -and
           ((Get-Content -LiteralPath (Join-Path $agy2 'config.json') -Raw) -eq $configContent)) 'user hooks.json and config.json are untouched'
    $v2b = Invoke-RepoScript $h2 'verify.ps1' @('-Tools', 'antigravity')
    Check ($v2b.Code -eq 1 -and $v2b.Out -match 'AGENTS\.md\.claude-config') 'verify reports AGENTS.md aside difference'

    Write-Host ''
    Write-Host '=== Coexistence with Gemini CLI and selective uninstall ==='
    $h3 = New-Home 'coexist'
    $agy3 = Join-Path $h3 '.gemini' 'config'
    New-Item -ItemType Directory -Path $agy3 -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $agy3 'hooks.json'), '{"userHook":true}')
    $r3 = Invoke-RepoScript $h3 'install.ps1' @('-Tools', 'gemini,antigravity')
    Check ($r3.Code -eq 0) '-Tools gemini,antigravity exits 0'
    Check ((Test-Path (Join-Path $h3 '.gemini' '.install-manifest.json')) -and
           (Test-Path (Join-Path $agy3 '.install-manifest-agy.json')) -and
           (Test-Path (Join-Path $h3 '.gemini' 'GEMINI.md')) -and
           (Test-Path (Join-Path $agy3 'AGENTS.md'))) 'separate manifests and layouts exist without collision'
    $v3 = Invoke-RepoScript $h3 'verify.ps1' @('-Tools', 'gemini,antigravity')
    Check ($v3.Code -eq 0) 'verify.ps1 -Tools gemini,antigravity passes'

    $u3 = Invoke-RepoScript $h3 'install.ps1' @('-Uninstall', 'antigravity')
    Check ($u3.Code -eq 0) 'uninstall antigravity exits 0'
    Check (-not (Test-Path (Join-Path $agy3 'agents')) -and
           -not (Test-Path (Join-Path $agy3 'AGENTS.md')) -and
           -not (Test-Path (Join-Path $agy3 '.install-manifest-agy.json'))) 'tracked antigravity files and manifest are removed'
    Check (((Get-Content -LiteralPath (Join-Path $agy3 'hooks.json') -Raw) -eq '{"userHook":true}') -and
           (Test-Path (Join-Path $h3 '.gemini' 'agents' 'code-reviewer.md')) -and
           (Test-Path (Join-Path $h3 '.gemini' 'settings.json')) -and
           (Test-Path (Join-Path $h3 '.gemini' 'GEMINI.md')) -and
           (Test-Path (Join-Path $h3 '.agents' 'instructions.md'))) 'user hooks.json, Gemini CLI adapter and ~/.agents stay untouched'
    $v3g = Invoke-RepoScript $h3 'verify.ps1' @('-Tools', 'gemini')
    Check ($v3g.Code -eq 0) 'verify.ps1 -Tools gemini passes after uninstalling antigravity'

    Write-Host ''
    Write-Host "=== Results: $($script:Pass) passed, $($script:Fail) failed ==="
    if ($script:Fail -ne 0) { exit 1 }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
