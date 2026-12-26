# test-install-gemini.ps1
# The Gemini CLI target of scripts/install.ps1 and scripts/verify.ps1 (#1124),
# in a scratch HOME: what it installs and registers, what it leaves alone,
# what verify reports, and uninstall.
#
# Run: pwsh -NoProfile -File tests/scripts/test-install-gemini.ps1

#Requires -Version 7.0
$ErrorActionPreference = 'Stop'

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent (Split-Path -Parent $ScriptDir)
$Pwsh = (Get-Process -Id $PID).Path
$AskNote = 'the user has to run it in their own terminal'

$script:Pass = 0
$script:Fail = 0
function Pass($msg) { $script:Pass++; Write-Host "  PASS: $msg" }
function Fail($msg) { $script:Fail++; Write-Host "  FAIL: $msg" }
function Check($cond, $msg) { if ($cond) { Pass $msg } else { Fail $msg } }

$work = Join-Path ([System.IO.Path]::GetTempPath()) "install-gemini-ps-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $work -Force | Out-Null

function New-Home($name) {
    $h = Join-Path $work "$name home"
    New-Item -ItemType Directory -Path $h -Force | Out-Null
    return $h
}

function Invoke-RepoScript($homeDir, $scriptName, $scriptArgs) {
    $saved = @{}
    $set = @{
        HOME = $homeDir; USERPROFILE = $homeDir
        GEMINI_HOME = $null; CODEX_HOME = $null; INSTALL_TOOLS = $null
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
    Write-Host '=== install.ps1 -Tools gemini ==='
    $h = New-Home 'only'
    $r = Invoke-RepoScript $h 'install.ps1' @('-Tools', 'gemini')
    Check ($r.Code -eq 0) 'gemini-only install exits 0'
    if ($r.Code -ne 0) { Write-Host $r.Out }

    $gemini = Join-Path $h '.gemini'
    Check (-not (Test-Path (Join-Path $h '.claude'))) 'gemini-only install creates nothing under ~/.claude'
    Check (-not (Test-Path (Join-Path $h '.codex'))) 'gemini-only install creates nothing under ~/.codex'
    Check ((Test-Path (Join-Path $gemini 'hooks' 'before-tool.ps1')) -and
           (Test-Path (Join-Path $gemini 'hooks' 'guards' 'dangerous-command-guard.ps1')) -and
           (Test-Path (Join-Path $gemini 'agents' 'code-reviewer.md'))) 'entry, guards and agents are installed'
    Check ((Test-Path (Join-Path $h '.agents' 'instructions.md')) -and
           (Test-Path (Join-Path $h '.agents' 'skills' 'ci-fix' 'SKILL.md'))) 'shared tree is installed under ~/.agents'

    $settings = Get-Content -LiteralPath (Join-Path $gemini 'settings.json') -Raw | ConvertFrom-Json
    Check ($settings.hooks.BeforeTool[0].matcher -eq 'run_shell_command') 'settings.json registers BeforeTool with run_shell_command matcher'
    Check ($settings.context.fileName -contains 'AGENTS.md') 'settings.json configures context.fileName with AGENTS.md'

    $v = Invoke-RepoScript $h 'verify.ps1' @('-Tools', 'gemini')
    Check ($v.Code -eq 0) 'verify.ps1 -Tools gemini passes a fresh install'
    if ($v.Code -ne 0) { Write-Host $v.Out }

    Add-Content -LiteralPath (Join-Path $gemini 'hooks' 'guards' 'merge-gate-guard.ps1') -Value '# local edit'
    $v2 = Invoke-RepoScript $h 'verify.ps1' @('-Tools', 'gemini')
    Check ($v2.Code -eq 1 -and $v2.Out -match 'DIFF: gemini hooks/guards/merge-gate-guard\.ps1') 'verify fails on a changed guard and names it'

    Write-Host ''
    Write-Host '=== settings.json auto-merge and GEMINI.md preservation ==='
    $h2 = New-Home 'own'
    $g2 = Join-Path $h2 '.gemini'
    New-Item -ItemType Directory -Path $g2 -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $g2 'settings.json'), '{"theme":"dark"}')
    [System.IO.File]::WriteAllText((Join-Path $g2 'GEMINI.md'), '# My Gemini rules')
    $r2 = Invoke-RepoScript $h2 'install.ps1' @('-Tools', 'gemini')
    Check ($r2.Code -eq 0) 'install with existing user files exits 0'
    $merged = Get-Content -LiteralPath (Join-Path $g2 'settings.json') -Raw | ConvertFrom-Json
    Check ($merged.theme -eq 'dark' -and
           $merged.hooks.BeforeTool.Count -eq 1 -and
           ($merged.context.fileName -contains 'AGENTS.md') -and
           ($merged.context.fileName -contains 'GEMINI.md') -and
           -not (Test-Path (Join-Path $g2 'settings.json.claude-config'))) 'valid user settings.json is auto-merged preserving existing keys'
    Check ((Get-Content -LiteralPath (Join-Path $g2 'GEMINI.md') -Raw) -eq '# My Gemini rules' -and
           (Test-Path (Join-Path $g2 'GEMINI.md.claude-config'))) 'user GEMINI.md is kept and aside copy is written'
    $r2Again = Invoke-RepoScript $h2 'install.ps1' @('-Tools', 'gemini')
    $mergedAgain = Get-Content -LiteralPath (Join-Path $g2 'settings.json') -Raw | ConvertFrom-Json
    Check ($r2Again.Code -eq 0 -and $mergedAgain.hooks.BeforeTool.Count -eq 1 -and
           $r2Again.Out -match 'Gemini settings\.json already current') 're-running install on merged settings.json is idempotent'
    $u2 = Invoke-RepoScript $h2 'install.ps1' @('-Uninstall', 'gemini')
    Check ($u2.Code -eq 0 -and (Test-Path (Join-Path $g2 'settings.json'))) 'uninstall preserves user-owned auto-merged settings.json'

    $h2b = New-Home 'invalid'
    $g2b = Join-Path $h2b '.gemini'
    New-Item -ItemType Directory -Path $g2b -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $g2b 'settings.json'), '{not json')
    $r2b = Invoke-RepoScript $h2b 'install.ps1' @('-Tools', 'gemini')
    Check ($r2b.Code -eq 0 -and
           (Get-Content -LiteralPath (Join-Path $g2b 'settings.json') -Raw) -eq '{not json' -and
           (Test-Path (Join-Path $g2b 'settings.json.claude-config'))) 'invalid JSON settings.json is kept and aside copy is written'
    $v2b = Invoke-RepoScript $h2b 'verify.ps1' @('-Tools', 'gemini')
    Check ($v2b.Code -eq 1 -and $v2b.Out -match 'settings\.json\.claude-config') 'verify reports settings.json aside difference on invalid JSON'

    Write-Host ''
    Write-Host '=== uninstall gemini ==='
    $h3 = New-Home 'uninstall'
    $null = Invoke-RepoScript $h3 'install.ps1' @('-Tools', 'gemini')
    $g3 = Join-Path $h3 '.gemini'
    [System.IO.File]::WriteAllText((Join-Path $g3 'oauth_creds.json'), 'keep me')
    $u = Invoke-RepoScript $h3 'install.ps1' @('-Uninstall', 'gemini')
    Check ($u.Code -eq 0) 'uninstall gemini exits 0'
    Check (-not (Test-Path (Join-Path $g3 'hooks' 'before-tool.ps1')) -and
           -not (Test-Path (Join-Path $g3 'settings.json')) -and
           -not (Test-Path (Join-Path $g3 'GEMINI.md')) -and
           -not (Test-Path (Join-Path $g3 '.install-manifest.json'))) 'tracked gemini files are removed'
    Check ((Get-Content -LiteralPath (Join-Path $g3 'oauth_creds.json') -Raw) -eq 'keep me' -and
           (Test-Path (Join-Path $h3 '.agents' 'instructions.md'))) 'user files and ~/.agents stay'

    Write-Host ''
    Write-Host "=== Results: $($script:Pass) passed, $($script:Fail) failed ==="
    if ($script:Fail -ne 0) { exit 1 }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
