#!/usr/bin/env pwsh
#Requires -Version 7.0
# Test suite for the Gemini CLI BeforeTool entry adapters/gemini/hooks/before-tool.ps1
# (#1124): a Gemini hook input on stdin, the PowerShell core guards run on
# tool_input.command, and the answer in the contract Gemini honours: exit 0
# with no output to allow, exit 2 with a non-empty reason on stderr to block,
# and an ask of a core guard sent as a block whose reason says the user has to
# run the command.
# Run: pwsh tests/hooks/test-gemini-hook.ps1

$ErrorActionPreference = 'Stop'

$script:RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path))
$script:Entry = Join-Path $script:RepoRoot 'adapters' 'gemini' 'hooks' 'before-tool.ps1'
$script:CoreDir = Join-Path $script:RepoRoot 'core' 'guards'
$script:AskNote = 'the user has to run it in their own terminal'
$script:Passed = 0
$script:Failed = 0
$script:Errors = [System.Collections.Generic.List[string]]::new()

$script:Tmp = Join-Path ([System.IO.Path]::GetTempPath()) "gemini-hook-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $script:Tmp -Force | Out-Null
$script:InFile = Join-Path $script:Tmp 'in'
$script:OutFile = Join-Path $script:Tmp 'out'
$script:ErrFile = Join-Path $script:Tmp 'err'

function Pass { param([string]$Label) $script:Passed++; Write-Host "  PASS: $Label" -ForegroundColor Green }
function Fail {
    param([string]$Label)
    $script:Failed++
    $script:Errors.Add("FAIL: $Label")
    Write-Host "  FAIL: $Label" -ForegroundColor Red
}

function New-Payload {
    param([string]$Command, [string]$Cwd = $script:RepoRoot, [string]$Tool = 'run_shell_command')
    return (@{ hook_event_name = 'BeforeTool'; tool_name = $Tool; tool_input = @{ command = $Command }; cwd = $Cwd } | ConvertTo-Json -Compress -Depth 5)
}

function Invoke-Entry {
    param([string]$Path, [string]$Stdin)
    [System.IO.File]::WriteAllText($script:InFile, $Stdin)
    $p = Start-Process -FilePath (Get-Process -Id $PID).Path `
        -ArgumentList @('-NoProfile', '-File', $Path) `
        -RedirectStandardInput $script:InFile -RedirectStandardOutput $script:OutFile `
        -RedirectStandardError $script:ErrFile -NoNewWindow -PassThru -Wait
    return [pscustomobject]@{
        Code = $p.ExitCode
        Out  = ([System.IO.File]::ReadAllText($script:OutFile)).Trim()
        Err  = ([System.IO.File]::ReadAllText($script:ErrFile)).Trim()
    }
}

function Assert-Answer {
    param($Result, [string]$Label, [int]$Code, [string]$ErrPart)
    if ($Result.Code -ne $Code) {
        Fail "$Label - exit $($Result.Code), expected $Code (stderr: $($Result.Err))"
    } elseif ($Result.Out -ne '') {
        Fail "$Label - stdout should be empty, got: $($Result.Out)"
    } elseif ($ErrPart -eq '' -and $Result.Err -ne '') {
        Fail "$Label - stderr should be empty, got: $($Result.Err)"
    } elseif ($ErrPart -ne '' -and $Result.Err -eq '') {
        Fail "$Label - exit $($Result.Code) with an empty reason on stderr"
    } elseif ($ErrPart -ne '' -and -not $Result.Err.Contains($ErrPart)) {
        Fail "$Label - stderr lacks '$ErrPart': $($Result.Err)"
    } else {
        Pass $Label
    }
}

try {
    Write-Host '=== Gemini BeforeTool entry (before-tool.ps1) ==='

    $r = Invoke-Entry $script:Entry (New-Payload 'ls -la')
    Assert-Answer $r 'allow: ls exits 0 with no output' 0 ''

    $r = Invoke-Entry $script:Entry (New-Payload 'git push origin main')
    Assert-Answer $r "block: push to main exits 2 with the guard's reason" 2 "Direct push to protected branch 'main'"

    $r = Invoke-Entry $script:Entry (New-Payload 'git clean -fd')
    Assert-Answer $r 'ask: git clean -f exits 2' 2 $script:AskNote
    if ($r.Err.StartsWith('git clean -f permanently deletes untracked files')) {
        Pass "ask: the guard's reason comes first, before the note"
    } else {
        Fail "ask: expected the core reason first, got: $($r.Err)"
    }

    $r = Invoke-Entry $script:Entry (New-Payload 'cat .env')
    Assert-Answer $r 'block: bash-sensitive-read-guard is reached' 2 'Bash read of sensitive file blocked'
    $r = Invoke-Entry $script:Entry (New-Payload 'echo $GITHUB_TOKEN')
    Assert-Answer $r 'block: shell-env-secret-guard is reached' 2 'refusing to print a secret-bearing env var'

    $r = Invoke-Entry $script:Entry (New-Payload 'printenv')
    Assert-Answer $r 'allow with a note: the note is dropped, exit 0 with no output' 0 ''

    $repo = Join-Path $script:Tmp 'repo'
    New-Item -ItemType Directory -Path (Join-Path $repo 'sub') -Force | Out-Null
    & git -C $repo init -q
    $r = Invoke-Entry $script:Entry (New-Payload 'rm -rf ../x' $repo)
    Assert-Answer $r 'cwd: rm -rf ../x from the top level is blocked as an ask' 2 $script:AskNote
    $r = Invoke-Entry $script:Entry (New-Payload 'rm -rf ../x' (Join-Path $repo 'sub'))
    Assert-Answer $r 'cwd: rm -rf ../x from a subdirectory is allowed' 0 ''

    $r = Invoke-Entry $script:Entry (New-Payload 'rm -rf /' $script:RepoRoot 'write_file')
    Assert-Answer $r 'not run_shell_command: write_file is allowed' 0 ''

    Write-Host ''
    Write-Host '=== fail-closed paths ==='

    $r = Invoke-Entry $script:Entry 'not json'
    Assert-Answer $r 'unreadable input: exits 2 with a reason' 2 'not a JSON object'
    $r = Invoke-Entry $script:Entry ''
    Assert-Answer $r 'empty input: exits 2 with a reason' 2 'no hook input'
    $r = Invoke-Entry $script:Entry '{"tool_name":"run_shell_command","tool_input":{}}'
    Assert-Answer $r 'run_shell_command without a command: exits 2 with a reason' 2 'without a tool_input.command'

    $bare = Join-Path $script:Tmp 'bare'
    New-Item -ItemType Directory -Path $bare -Force | Out-Null
    Copy-Item -LiteralPath $script:Entry -Destination $bare
    $r = Invoke-Entry (Join-Path $bare 'before-tool.ps1') (New-Payload 'ls')
    Assert-Answer $r 'core guard missing: exits 2 with a reason' 2 'core guard missing'

    $stub = Join-Path $script:Tmp 'stub'
    New-Item -ItemType Directory -Path (Join-Path $stub 'guards') -Force | Out-Null
    Copy-Item -LiteralPath $script:Entry -Destination $stub
    foreach ($g in 'bash-sensitive-read-guard', 'shell-env-secret-guard', 'merge-gate-guard') {
        Copy-Item -LiteralPath (Join-Path $script:CoreDir "$g.ps1") -Destination (Join-Path $stub 'guards')
    }
    $stubGuard = Join-Path $stub 'guards' 'dangerous-command-guard.ps1'
    Set-Content -LiteralPath $stubGuard -Value 'exit 5'
    $r = Invoke-Entry (Join-Path $stub 'before-tool.ps1') (New-Payload 'ls')
    Assert-Answer $r 'guard without a verdict: exits 2 with a reason' 2 'no verdict'
    Set-Content -LiteralPath $stubGuard -Value 'exit 2'
    $r = Invoke-Entry (Join-Path $stub 'before-tool.ps1') (New-Payload 'ls')
    Assert-Answer $r 'guard block with empty stderr: exits 2 with a reason' 2 'blocked without a reason'
    Set-Content -LiteralPath $stubGuard -Value '$null = 1'
    $r = Invoke-Entry (Join-Path $stub 'before-tool.ps1') (New-Payload 'ls')
    Assert-Answer $r 'guard that ends without exit: exits 2 with a reason' 2 'no verdict'

    $inst = Join-Path $script:Tmp 'inst' 'hooks'
    New-Item -ItemType Directory -Path (Join-Path $inst 'guards') -Force | Out-Null
    Copy-Item -LiteralPath $script:Entry -Destination $inst
    Get-ChildItem -LiteralPath $script:CoreDir -Filter '*.ps1' -File | Copy-Item -Destination (Join-Path $inst 'guards')
    $r = Invoke-Entry (Join-Path $inst 'before-tool.ps1') (New-Payload 'git clean -fd')
    Assert-Answer $r 'installed layout: the entry finds guards/ and blocks the ask' 2 'git clean -f permanently deletes untracked files'
} finally {
    Remove-Item -LiteralPath $script:Tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host "=== Results: $($script:Passed) passed, $($script:Failed) failed ==="
if ($script:Errors.Count -gt 0) {
    Write-Host ''
    foreach ($err in $script:Errors) {
        Write-Host "  $err"
    }
}
exit ([int]($script:Failed -gt 0))
