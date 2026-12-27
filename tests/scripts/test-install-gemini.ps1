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

$script:Pass = 0
$script:Fail = 0
function Pass($msg) { $script:Pass++; Write-Host "  PASS: $msg" }
function Fail($msg) { $script:Fail++; Write-Host "  FAIL: $msg" }
function Check($cond, $msg) { if ($cond) { Pass $msg } else { Fail $msg } }

$work = Join-Path ([System.IO.Path]::GetTempPath()) "install-gemini-ps-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $work -Force | Out-Null
$sep = [System.IO.Path]::PathSeparator
$cleanPath = @($env:PATH -split [regex]::Escape([string]$sep) | Where-Object {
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
    Write-Host '=== install.ps1 -Tools gemini ==='
    $h = New-Home 'only'
    $r = Invoke-RepoScript $h 'install.ps1' @('-Tools', 'gemini')
    Check ($r.Code -eq 0) 'gemini-only install exits 0'
    if ($r.Code -ne 0) { Write-Host $r.Out }

    $gemini = Join-Path $h '.gemini'
    Check (-not (Test-Path (Join-Path $h '.claude'))) 'gemini-only install creates nothing under ~/.claude'
    Check (-not (Test-Path (Join-Path $h '.codex'))) 'gemini-only install creates nothing under ~/.codex'
    Check ((Test-Path (Join-Path $gemini 'agents' 'code-reviewer.md')) -and
           (Test-Path (Join-Path $gemini 'GEMINI.md')) -and
           -not (Test-Path (Join-Path $gemini 'hooks'))) 'agents and GEMINI.md are installed without hooks'
    Check ((Test-Path (Join-Path $h '.agents' 'instructions.md')) -and
           (Test-Path (Join-Path $h '.agents' 'skills' 'ci-fix' 'SKILL.md'))) 'shared tree is installed under ~/.agents'

    $settings = Get-Content -LiteralPath (Join-Path $gemini 'settings.json') -Raw | ConvertFrom-Json
    Check (($settings.context.fileName -contains 'AGENTS.md') -and ($settings.context.fileName -contains 'GEMINI.md') -and ($null -eq $settings.hooks)) 'settings.json configures context.fileName without hooks'

    $v = Invoke-RepoScript $h 'verify.ps1' @('-Tools', 'gemini')
    Check ($v.Code -eq 0) 'verify.ps1 -Tools gemini passes a fresh install'
    if ($v.Code -ne 0) { Write-Host $v.Out }

    Add-Content -LiteralPath (Join-Path $gemini 'agents' 'code-reviewer.md') -Value "`n# local edit"
    $v2 = Invoke-RepoScript $h 'verify.ps1' @('-Tools', 'gemini')
    Check ($v2.Code -eq 1 -and $v2.Out -match 'DIFF: gemini agents/code-reviewer\.md') 'verify fails on a changed agent role and names it'
    Copy-Item -LiteralPath (Join-Path $RepoRoot 'adapters' 'gemini' 'agents' 'code-reviewer.md') -Destination (Join-Path $gemini 'agents' 'code-reviewer.md') -Force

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
           ($null -eq $merged.hooks) -and
           ($merged.context.fileName -contains 'AGENTS.md') -and
           ($merged.context.fileName -contains 'GEMINI.md') -and
           -not (Test-Path (Join-Path $g2 'settings.json.claude-config'))) 'valid user settings.json is auto-merged preserving existing keys'
    Check ((Get-Content -LiteralPath (Join-Path $g2 'GEMINI.md') -Raw) -eq '# My Gemini rules' -and
           (Test-Path (Join-Path $g2 'GEMINI.md.claude-config'))) 'user GEMINI.md is kept and aside copy is written'
    $r2Again = Invoke-RepoScript $h2 'install.ps1' @('-Tools', 'gemini')
    $mergedAgain = Get-Content -LiteralPath (Join-Path $g2 'settings.json') -Raw | ConvertFrom-Json
    Check ($r2Again.Code -eq 0 -and ($null -eq $mergedAgain.hooks) -and
           ($mergedAgain.context.fileName.Count -eq 2) -and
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
    Write-Host '=== legacy hook migration ==='
    $h4 = New-Home 'legacy-migrate'
    $null = Invoke-RepoScript $h4 'install.ps1' @('-Tools', 'gemini')
    $g4 = Join-Path $h4 '.gemini'
    New-Item -ItemType Directory -Path (Join-Path $g4 'hooks' 'guards'), (Join-Path $g4 'hooks' 'lib') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $g4 'hooks' 'before-tool.sh'), "#!/bin/sh`nexit 0`n")
    [System.IO.File]::WriteAllText((Join-Path $g4 'hooks' 'before-tool.ps1'), "exit 0`n")
    [System.IO.File]::WriteAllText((Join-Path $g4 'hooks' 'guards' 'dangerous-command-guard.sh'), "#!/bin/sh`nexit 0`n")
    [System.IO.File]::WriteAllText((Join-Path $g4 'hooks' 'guards' 'dangerous-command-guard.ps1'), "exit 0`n")
    [System.IO.File]::WriteAllText((Join-Path $g4 'hooks' 'lib' 'tokenize-shell.sh'), "#!/bin/sh`n")
    [System.IO.File]::WriteAllText((Join-Path $g4 'settings.json'), @'
{
  "theme": "dark",
  "hooks": {
    "BeforeTool": [
      {
        "matcher": "run_shell_command",
        "hooks": [
          {"name": "my-custom-hook", "type": "command", "command": "echo hi"},
          {"name": "common-harness-guards", "type": "command", "command": "before-tool.ps1"}
        ]
      }
    ]
  }
}
'@)
    $m4Path = Join-Path $g4 '.install-manifest.json'
    $m4 = Get-Content -LiteralPath $m4Path -Raw | ConvertFrom-Json -AsHashtable
    foreach ($rel in @('hooks/before-tool.sh', 'hooks/before-tool.ps1', 'hooks/guards/dangerous-command-guard.sh', 'hooks/guards/dangerous-command-guard.ps1', 'hooks/lib/tokenize-shell.sh')) {
        $m4['files'][$rel] = (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $g4 $rel)).Hash.ToLowerInvariant()
    }
    [System.IO.File]::WriteAllText($m4Path, ($m4 | ConvertTo-Json -Depth 10))
    $r4 = Invoke-RepoScript $h4 'install.ps1' @('-Tools', 'gemini')
    $legacyRem = @(
        'hooks/before-tool.sh', 'hooks/before-tool.ps1',
        'hooks/guards/dangerous-command-guard.sh', 'hooks/guards/dangerous-command-guard.ps1',
        'hooks/lib/tokenize-shell.sh'
    ) | Where-Object { Test-Path -LiteralPath (Join-Path $g4 $_) }
    $s4 = Get-Content -LiteralPath (Join-Path $g4 'settings.json') -Raw | ConvertFrom-Json
    $names4 = @($s4.hooks.BeforeTool | ForEach-Object { $_.hooks } | ForEach-Object { $_.name })
    Check ($r4.Code -eq 0 -and $legacyRem.Count -eq 0 -and $s4.theme -eq 'dark' -and
           ($s4.context.fileName -contains 'AGENTS.md') -and ($s4.context.fileName -contains 'GEMINI.md') -and
           ($names4 -join ',') -eq 'my-custom-hook') 'reinstall prunes legacy hooks, removes common-harness-guards, and preserves custom settings'
    $v4 = Invoke-RepoScript $h4 'verify.ps1' @('-Tools', 'gemini')
    Check ($v4.Code -eq 0) 'verify.ps1 -Tools gemini passes after legacy migration'

    $h5 = New-Home 'legacy-uncleaned'
    $null = Invoke-RepoScript $h5 'install.ps1' @('-Tools', 'gemini')
    $g5 = Join-Path $h5 '.gemini'
    [System.IO.File]::WriteAllText((Join-Path $g5 'settings.json'), @'
{
  "context": {
    "fileName": ["AGENTS.md", "GEMINI.md"]
  },
  "hooks": {
    "BeforeTool": [
      {
        "matcher": "run_shell_command",
        "hooks": [{"name": "common-harness-guards", "type": "command", "command": "before-tool.ps1"}]
      }
    ]
  }
}
'@)
    $v5 = Invoke-RepoScript $h5 'verify.ps1' @('-Tools', 'gemini')
    Check ($v5.Code -eq 1 -and $v5.Out -match 'still registers removed before-tool hook') 'verify fails when settings.json still registers removed before-tool hook'

    Write-Host ''
    Write-Host '=== uninstall gemini ==='
    $h3 = New-Home 'uninstall'
    $null = Invoke-RepoScript $h3 'install.ps1' @('-Tools', 'gemini')
    $g3 = Join-Path $h3 '.gemini'
    [System.IO.File]::WriteAllText((Join-Path $g3 'oauth_creds.json'), 'keep me')
    $u = Invoke-RepoScript $h3 'install.ps1' @('-Uninstall', 'gemini')
    Check ($u.Code -eq 0) 'uninstall gemini exits 0'
    Check (-not (Test-Path (Join-Path $g3 'agents' 'code-reviewer.md')) -and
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
