<#
.SYNOPSIS
    Codex `notify` entry point.

.DESCRIPTION
    Codex only supports a single notify program, and the Codex desktop app had
    already registered its computer-use helper there. This wrapper therefore

      1. forwards the original payload to that helper (so computer-use keeps
         working exactly as before), and
      2. raises the shared signal tone + Windows toast.

    Codex appends the event payload as the last argument, e.g.
        { "type": "agent-turn-complete", "turn-id": "...", ... }
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$CodexArgs
)

$ErrorActionPreference = 'Continue'

$notifier = Join-Path $PSScriptRoot 'notify.ps1'
$payload = if ($CodexArgs -and $CodexArgs.Count -gt 0) { $CodexArgs[-1] } else { '' }

# install.ps1 records whatever `notify` program was configured before, so the
# original integration (e.g. the Codex desktop computer-use helper) keeps
# running. The path differs per machine, so it must not be hardcoded here.
$forward = $null
$configPath = Join-Path $PSScriptRoot 'config.json'
if (Test-Path -LiteralPath $configPath) {
    try {
        $forward = (Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json).codexForward
    } catch {
        $forward = $null
    }
}

if ($forward -and $forward.Count -ge 1 -and (Test-Path -LiteralPath $forward[0])) {
    try {
        $forwardArgs = @()
        if ($forward.Count -gt 1) { $forwardArgs += $forward[1..($forward.Count - 1)] }
        $forwardArgs += $payload
        Start-Process -FilePath $forward[0] -ArgumentList $forwardArgs -WindowStyle Hidden | Out-Null
    } catch {
        # The helper is optional - never let it break the notification.
    }
}

$kind = 'done'
$message = 'Task abgeschlossen - wartet auf dich.'
try {
    $event = $payload | ConvertFrom-Json
    switch ($event.type) {
        'agent-turn-complete' {
            $kind = 'done'
            if ($event.'last-assistant-message') {
                $text = [string]$event.'last-assistant-message'
                if ($text.Length -gt 160) { $text = $text.Substring(0, 157) + '...' }
                $message = $text
            }
        }
        default { $kind = 'input'; $message = "Codex: $($event.type)" }
    }
} catch {
    # Unparseable payload - fall back to the generic "done" notification.
}

& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $notifier -Source 'Codex' -Kind $kind -Message $message
