<#
.SYNOPSIS
    Plays a short signal tone and shows a Windows toast notification.

.DESCRIPTION
    Shared notifier for the coding agents (Claude Code, Codex, Antigravity/agy).
    It is invoked from each agent's lifecycle hook when a turn is finished or
    when the agent is waiting for a user decision.

    Must be run with Windows PowerShell 5.1 (powershell.exe): the WinRT toast
    APIs are not loadable from PowerShell 7 (pwsh.exe).

.PARAMETER Source
    Name of the agent, used as the toast headline (e.g. "Claude Code").

.PARAMETER Kind
    "done"  - the agent finished and waits for the next instruction. Suppressed
              when the transcript shows the turn ended by dispatching
              backgrounded work (an async Bash command, a forked/background
              Agent, Monitor, ScheduleWakeup) with nothing said afterwards -
              a later turn will fire its own "done" once that work lands.
    "input" - the agent needs a decision / permission / answer

.PARAMETER Message
    Optional body text. When omitted, a default text is used, enriched with
    the working directory taken from the hook payload on stdin (if present).

.PARAMETER EmitJson
    Write an empty JSON object to stdout. Required for agents (agy) that parse
    the hook's stdout as JSON.

.NOTES
    Set AGENT_NOTIFY_DISABLE=1 to silence all notifications.
#>
[CmdletBinding()]
param(
    [string]$Source = 'Agent',
    [ValidateSet('done', 'input')]
    [string]$Kind = 'done',
    [string]$Message,
    [switch]$EmitJson
)

$ErrorActionPreference = 'Continue'

function Read-HookPayload {
    # Hooks deliver a JSON payload on stdin. Reading it is best effort: the
    # notification must never fail because the payload is missing or malformed.
    if (-not [Console]::IsInputRedirected) { return $null }
    try {
        $raw = [Console]::In.ReadToEnd()
        if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
        return $raw | ConvertFrom-Json
    } catch {
        return $null
    }
}

function Get-ContextSuffix {
    param($Payload)
    if ($null -eq $Payload) { return '' }
    $cwd = $null
    foreach ($name in 'cwd', 'workingDir', 'workspaceRoot', 'project_dir') {
        if ($Payload.PSObject.Properties.Name -contains $name -and $Payload.$name) {
            $cwd = [string]$Payload.$name
            break
        }
    }
    if (-not $cwd) { return '' }
    return " [$(Split-Path -Leaf $cwd)]"
}

function Test-BackgroundWorkPending {
    # "done" must stay quiet when the turn only kicked off backgrounded work
    # (async Bash, a forked Agent, Monitor, ScheduleWakeup) and said nothing
    # else - a genuine finish always ends in text, and the real "done" fires
    # on the later turn that reports back once that work lands.
    param($Payload)

    if ($null -eq $Payload) { return $false }
    if ($Payload.PSObject.Properties.Name -notcontains 'transcript_path') { return $false }
    $path = $Payload.transcript_path
    if (-not $path -or -not (Test-Path -LiteralPath $path)) { return $false }

    try {
        $stream = [System.IO.File]::Open($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $reader = New-Object System.IO.StreamReader($stream)
        $tailBytes = 200KB
        if ($stream.Length -gt $tailBytes) {
            $stream.Seek(-$tailBytes, [System.IO.SeekOrigin]::End) | Out-Null
            [void]$reader.ReadLine() # discard partial line cut by the seek
        }
        $lines = New-Object System.Collections.Generic.List[string]
        while (-not $reader.EndOfStream) { $lines.Add($reader.ReadLine()) }
        $reader.Close()
        $stream.Close()
    } catch {
        return $false
    }

    $backgroundTools = @('Agent', 'Monitor', 'ScheduleWakeup')

    for ($i = $lines.Count - 1; $i -ge 0; $i--) {
        if ([string]::IsNullOrWhiteSpace($lines[$i])) { continue }
        try { $entry = $lines[$i] | ConvertFrom-Json } catch { continue }
        if ($entry.type -ne 'assistant') { continue }

        $content = $entry.message.content
        if (-not $content -or $content.Count -eq 0) { return $false }
        $last = $content[$content.Count - 1]
        if ($last.type -ne 'tool_use') { return $false }

        if ($last.name -eq 'Bash') { return $last.input.run_in_background -eq $true }
        return $backgroundTools -contains $last.name
    }
    return $false
}

function Invoke-SignalTone {
    param([string]$Kind)

    # Bell-like tones rendered by make-sounds.ps1. Run that script to switch
    # the timbre (-Variant chime|glass|marimba).
    $wav = Join-Path $PSScriptRoot "$Kind.wav"
    if (Test-Path -LiteralPath $wav) {
        try {
            $player = New-Object System.Media.SoundPlayer $wav
            $player.PlaySync()
            $player.Dispose()
            return
        } catch {
            # Fall through to the beeper below.
        }
    }

    try {
        if ($Kind -eq 'input') {
            [Console]::Beep(1175, 110)
            [Console]::Beep(1568, 160)
        } else {
            [Console]::Beep(1047, 110)
            [Console]::Beep(1568, 170)
        }
    } catch {
        # No audio device available - the toast alone has to do.
    }
}

function Show-Toast {
    param([string]$Title, [string]$Body, [string]$Kind)

    # AppUserModelID of the Windows PowerShell start menu entry. Using a
    # registered AUMID is what makes the toast appear in the Action Center
    # instead of being dropped silently.
    $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'

    [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
    [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]

    $escTitle = [System.Security.SecurityElement]::Escape($Title)
    $escBody = [System.Security.SecurityElement]::Escape($Body)
    $scenario = if ($Kind -eq 'input') { ' scenario="reminder"' } else { '' }

    # Silent: the tone comes from Invoke-SignalTone, otherwise it doubles up
    # with the Windows default notification sound.
    $xml = @"
<toast$scenario>
  <visual>
    <binding template="ToastGeneric">
      <text>$escTitle</text>
      <text>$escBody</text>
    </binding>
  </visual>
  <audio silent="true" />
</toast>
"@

    $doc = New-Object Windows.Data.Xml.Dom.XmlDocument
    $doc.LoadXml($xml)
    $toast = New-Object Windows.UI.Notifications.ToastNotification $doc
    [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show($toast)
}

if ($env:AGENT_NOTIFY_DISABLE -eq '1') {
    if ($EmitJson) { '{}' }
    return
}

$payload = Read-HookPayload
$suffix = Get-ContextSuffix -Payload $payload

if ($Kind -eq 'done' -and (Test-BackgroundWorkPending -Payload $payload)) {
    Write-Verbose 'Suppressing done notification: turn ended on backgrounded work, not a real finish.'
    if ($EmitJson) { '{}' }
    return
}

if (-not $Message) {
    if ($payload -and $payload.PSObject.Properties.Name -contains 'message' -and $payload.message) {
        $Message = [string]$payload.message
    } elseif ($Kind -eq 'input') {
        $Message = 'Wartet auf deine Entscheidung.'
    } else {
        $Message = 'Task abgeschlossen - wartet auf dich.'
    }
}

$title = if ($Kind -eq 'input') { "$Source - Entscheidung noetig$suffix" } else { "$Source - fertig$suffix" }

Invoke-SignalTone -Kind $Kind
try {
    Show-Toast -Title $title -Body $Message -Kind $Kind
} catch {
    # A failed toast must not break the agent's hook.
}

if ($EmitJson) { '{}' }
