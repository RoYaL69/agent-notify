<#
.SYNOPSIS
    Installs the agent notification hooks on this machine.

.DESCRIPTION
    Wires the shared notifier into every coding agent that is present:

      Claude Code  ~/.claude/settings.json        Stop + Notification hooks
      Codex        ~/.codex/config.toml           notify program
      Antigravity  ~/.gemini/config/hooks.json    Stop hook

    Agents that are not installed are skipped. Every modified file is backed up
    next to the original before it is touched. Running the script again is safe:
    existing agent-notify entries are replaced, not duplicated.

    All paths are derived from this script's own location and $env:USERPROFILE,
    so the folder can be copied to any Windows machine as-is.

.PARAMETER Targets
    Which agents to wire up. Defaults to all three; an agent that is not
    installed is skipped regardless.

.PARAMETER Variant
    Sound set to render: chime (default), glass or marimba.

.PARAMETER Force
    Re-render the WAV files even if they already exist.

.EXAMPLE
    powershell.exe -ExecutionPolicy Bypass -File .\install.ps1

.EXAMPLE
    powershell.exe -ExecutionPolicy Bypass -File .\install.ps1 -Targets Claude,Codex -Variant glass

.NOTES
    setup.ps1 is the point-and-click front end for this script.
#>
[CmdletBinding()]
param(
    [ValidateSet('Claude', 'Codex', 'Antigravity')]
    [string[]]$Targets = @('Claude', 'Codex', 'Antigravity'),
    [ValidateSet('chime', 'glass', 'marimba')]
    [string]$Variant = 'chime',
    [switch]$Force
)

$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
$notifier = Join-Path $root 'notify.ps1'
$codexWrapper = Join-Path $root 'codex-notify.ps1'
$soundMaker = Join-Path $root 'make-sounds.ps1'

foreach ($required in $notifier, $codexWrapper, $soundMaker) {
    if (-not (Test-Path -LiteralPath $required)) {
        throw "Missing file: $required - copy the whole .agent-notify folder, not single files."
    }
}

$results = [System.Collections.Generic.List[string]]::new()

function Write-TextFile {
    # .NET instead of Set-Content: on machines with aggressive AV/EDR the
    # cmdlet occasionally hits "file is used by another process".
    param([string]$Path, [string]$Content)
    [System.IO.File]::WriteAllText($Path, $Content, (New-Object System.Text.UTF8Encoding($false)))
}

function Backup-File {
    param([string]$Path)
    if (Test-Path -LiteralPath $Path) {
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        Copy-Item -LiteralPath $Path -Destination "$Path.$stamp.bak" -Force
    }
}

function New-HookGroup {
    param([string]$Kind, [string]$Source)
    return [pscustomobject]@{
        hooks = @(
            [pscustomobject]@{
                type    = 'command'
                command = 'powershell.exe'
                args    = @(
                    '-NoProfile', '-ExecutionPolicy', 'Bypass',
                    '-File', $notifier,
                    '-Source', $Source,
                    '-Kind', $Kind
                )
                timeout = 15
                async   = $true
            }
        )
    }
}

function Remove-OwnGroups {
    param($Existing)
    # Drop groups installed by an earlier run so re-installing cannot stack up
    # duplicate notifications.
    if (-not $Existing) { return @() }
    return @($Existing | Where-Object {
            $json = $_ | ConvertTo-Json -Depth 10 -Compress
            $json -notlike '*notify.ps1*'
        })
}

# ---------------------------------------------------------------- sounds ----
$doneWav = Join-Path $root 'done.wav'
$inputWav = Join-Path $root 'input.wav'
if ($Force -or -not (Test-Path -LiteralPath $doneWav) -or -not (Test-Path -LiteralPath $inputWav)) {
    & $soundMaker -Variant $Variant -OutputDirectory $root | Out-Null
    $results.Add("sounds   : rendered ($Variant)")
} else {
    $results.Add("sounds   : already present (use -Force to re-render)")
}

# ----------------------------------------------------------- Claude Code ----
$claudeDir = Join-Path $env:USERPROFILE '.claude'
if ($Targets -notcontains 'Claude') {
    $results.Add('claude   : not selected')
} elseif (Test-Path -LiteralPath $claudeDir) {
    $settingsPath = Join-Path $claudeDir 'settings.json'
    if (Test-Path -LiteralPath $settingsPath) {
        $settings = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json
    } else {
        $settings = [pscustomobject]@{}
    }
    Backup-File $settingsPath

    if (-not ($settings.PSObject.Properties.Name -contains 'hooks') -or $null -eq $settings.hooks) {
        $settings | Add-Member -NotePropertyName 'hooks' -NotePropertyValue ([pscustomobject]@{}) -Force
    }

    foreach ($pair in @(@('Stop', 'done'), @('Notification', 'input'))) {
        $event = $pair[0]
        $kind = $pair[1]
        $existing = if ($settings.hooks.PSObject.Properties.Name -contains $event) { $settings.hooks.$event } else { @() }
        $kept = Remove-OwnGroups $existing
        $settings.hooks | Add-Member -NotePropertyName $event -NotePropertyValue (@($kept) + @(New-HookGroup -Kind $kind -Source 'Claude Code')) -Force
    }

    Write-TextFile -Path $settingsPath -Content ($settings | ConvertTo-Json -Depth 25)
    $results.Add("claude   : hooks written to $settingsPath")
} else {
    $results.Add('claude   : skipped (no ~/.claude)')
}

# ------------------------------------------------------------------ agy ----
$geminiConfig = Join-Path $env:USERPROFILE '.gemini\config'
if ($Targets -notcontains 'Antigravity') {
    $results.Add('agy      : not selected')
} elseif (Test-Path -LiteralPath $geminiConfig) {
    $hooksPath = Join-Path $geminiConfig 'hooks.json'
    if (Test-Path -LiteralPath $hooksPath) {
        $hooks = Get-Content -LiteralPath $hooksPath -Raw | ConvertFrom-Json
    } else {
        $hooks = [pscustomobject]@{}
    }
    Backup-File $hooksPath

    # Antigravity runs the command through `cmd /c`, so it is one string.
    $command = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "{0}" -Source Antigravity -Kind done -EmitJson' -f $notifier
    $spec = [pscustomobject]@{
        Stop = @(
            [pscustomobject]@{
                type    = 'command'
                command = $command
                timeout = 20
            }
        )
    }
    $hooks | Add-Member -NotePropertyName 'agent-notify' -NotePropertyValue $spec -Force
    Write-TextFile -Path $hooksPath -Content ($hooks | ConvertTo-Json -Depth 25)
    $results.Add("agy      : Stop hook written to $hooksPath")
} else {
    $results.Add('agy      : skipped (no ~/.gemini/config)')
}

# ---------------------------------------------------------------- Codex ----
$codexConfig = Join-Path $env:USERPROFILE '.codex\config.toml'
if ($Targets -notcontains 'Codex') {
    $results.Add('codex    : not selected')
} elseif (Test-Path -LiteralPath $codexConfig) {
    Backup-File $codexConfig
    # .NET file APIs, not Get-Content/Set-Content: the file is rewritten in
    # place and cmdlet read handles can still be open at that point.
    $lines = [System.Collections.Generic.List[string]][System.IO.File]::ReadAllLines($codexConfig)

    # Only the top-level table counts - a `notify` key inside a [section]
    # would mean something else entirely.
    $notifyIndex = -1
    $firstTable = $lines.Count
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^\s*\[') { $firstTable = $i; break }
    }
    for ($i = 0; $i -lt $firstTable; $i++) {
        if ($lines[$i] -match '^\s*notify\s*=') { $notifyIndex = $i; break }
    }

    # Preserve whatever program was registered before (Codex allows only one).
    $forward = @()
    if ($notifyIndex -ge 0 -and $lines[$notifyIndex] -notlike '*codex-notify.ps1*') {
        foreach ($m in [regex]::Matches($lines[$notifyIndex], '"((?:[^"\\]|\\.)*)"')) {
            $forward += ($m.Groups[1].Value -replace '\\\\', '\')
        }
    } else {
        $configPath = Join-Path $root 'config.json'
        if (Test-Path -LiteralPath $configPath) {
            $previous = (Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json).codexForward
            if ($previous) { $forward = @($previous) }
        }
    }

    $newLine = 'notify = [ "powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "{0}" ]' -f ($codexWrapper -replace '\\', '\\')
    if ($notifyIndex -ge 0) {
        $lines[$notifyIndex] = $newLine
    } else {
        $lines.Insert($firstTable, $newLine)
    }
    [System.IO.File]::WriteAllLines($codexConfig, $lines)

    $forwardNote = if ($forward.Count -gt 0) { "forwarding to $($forward[0] | Split-Path -Leaf)" } else { 'no previous notify program' }
    Write-TextFile -Path (Join-Path $root 'config.json') -Content (@{ codexForward = $forward } | ConvertTo-Json -Depth 5)
    $results.Add("codex    : notify written to $codexConfig ($forwardNote) - restart Codex")
} else {
    $results.Add('codex    : skipped (no ~/.codex/config.toml)')
}

Write-Host ''
Write-Host 'agent-notify installed:' -ForegroundColor Green
$results | ForEach-Object { Write-Host "  $_" }
Write-Host ''
Write-Host 'Test:' -ForegroundColor Cyan
Write-Host "  powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$notifier`" -Source Test -Kind done"
