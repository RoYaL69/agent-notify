<#
.SYNOPSIS
    Point-and-click setup for agent-notify.

.DESCRIPTION
    Two-page wizard:
      1. which agents to install into (auto-detected, missing ones disabled)
      2. which sound set to use, with a preview button per variant

    On "Installieren" it calls install.ps1 with the chosen options and shows
    the result. Start it by double-clicking setup.cmd, or run:

        powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\setup.ps1
#>
[CmdletBinding()]
param()

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$root = $PSScriptRoot
$installer = Join-Path $root 'install.ps1'
$soundMaker = Join-Path $root 'make-sounds.ps1'
$previewDir = Join-Path $root 'preview'

foreach ($required in $installer, $soundMaker) {
    if (-not (Test-Path -LiteralPath $required)) {
        [void][System.Windows.Forms.MessageBox]::Show(
            "Fehlende Datei:`n$required`n`nBitte den kompletten .agent-notify Ordner kopieren.",
            'agent-notify Setup', 'OK', 'Error')
        return
    }
}

# ------------------------------------------------------------- detection ----
$agents = @(
    [pscustomobject]@{
        Key    = 'Claude'
        Title  = 'Claude Code'
        Detail = 'Stop-Hook (fertig) + Notification-Hook (Entscheidung noetig)'
        Path   = Join-Path $env:USERPROFILE '.claude'
    }
    [pscustomobject]@{
        Key    = 'Codex'
        Title  = 'Codex'
        Detail = 'notify-Programm, leitet an ein bereits eingetragenes weiter'
        Path   = Join-Path $env:USERPROFILE '.codex\config.toml'
    }
    [pscustomobject]@{
        Key    = 'Antigravity'
        Title  = 'Antigravity (agy)'
        Detail = 'Stop-Hook, nur "fertig" - agy kennt kein Entscheidungs-Event'
        Path   = Join-Path $env:USERPROFILE '.gemini\config'
    }
)
foreach ($a in $agents) {
    $a | Add-Member -NotePropertyName Installed -NotePropertyValue (Test-Path -LiteralPath $a.Path) -Force
}

$variants = @(
    [pscustomobject]@{ Key = 'chime'; Title = 'Chime'; Detail = 'Warmes Dur-Arpeggio C6-E6-G6, weiche Glocke. Unaufdringlich.' }
    [pscustomobject]@{ Key = 'glass'; Title = 'Glass'; Detail = 'Heller und glasiger, laengerer Nachklang. Faellt mehr auf.' }
    [pscustomobject]@{ Key = 'marimba'; Title = 'Marimba'; Detail = 'Holzig, kurzer Decay, tiefere Lage. Am dezentesten.' }
)

$currentVariant = 'chime'
$variantFile = Join-Path $root 'sound-variant.txt'
if (Test-Path -LiteralPath $variantFile) {
    $stored = ([System.IO.File]::ReadAllText($variantFile)).Trim()
    if ($variants.Key -contains $stored) { $currentVariant = $stored }
}

# --------------------------------------------------------------- helpers ----
function Invoke-Preview {
    param([string]$Variant, [System.Windows.Forms.Form]$Owner)

    $wav = Join-Path $previewDir "$Variant-done.wav"
    if (-not (Test-Path -LiteralPath $wav)) {
        # Rendering takes a few seconds - do it once, on demand.
        $Owner.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
        try {
            $temp = Join-Path ([System.IO.Path]::GetTempPath()) ("agent-notify-" + [guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $temp -Force | Out-Null
            & $soundMaker -Variant $Variant -OutputDirectory $temp | Out-Null
            New-Item -ItemType Directory -Path $previewDir -Force | Out-Null
            Move-Item (Join-Path $temp 'done.wav') $wav -Force
            Move-Item (Join-Path $temp 'input.wav') (Join-Path $previewDir "$Variant-input.wav") -Force
            Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
        } catch {
            $Owner.Cursor = [System.Windows.Forms.Cursors]::Default
            [void][System.Windows.Forms.MessageBox]::Show(
                "Vorschau konnte nicht erzeugt werden:`n$($_.Exception.Message)",
                'agent-notify Setup', 'OK', 'Warning')
            return
        }
        $Owner.Cursor = [System.Windows.Forms.Cursors]::Default
    }

    try {
        $player = New-Object System.Media.SoundPlayer $wav
        $player.Play()   # async: the window stays responsive
    } catch {
        # no audio device - nothing to do
    }
}

function New-Label {
    param([string]$Text, [int]$X, [int]$Y, [int]$Width, [bool]$Dim = $false, [int]$Size = 9)
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text
    $l.Location = New-Object System.Drawing.Point($X, $Y)
    $l.Size = New-Object System.Drawing.Size($Width, 34)
    $l.Font = New-Object System.Drawing.Font('Segoe UI', $Size)
    if ($Dim) { $l.ForeColor = [System.Drawing.Color]::FromArgb(110, 110, 110) }
    return $l
}

# ------------------------------------------------------------------ form ----
$form = New-Object System.Windows.Forms.Form
$form.Text = 'agent-notify Setup'
$form.Size = New-Object System.Drawing.Size(580, 470)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.MinimizeBox = $false
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$form.BackColor = [System.Drawing.Color]::White

$header = New-Object System.Windows.Forms.Label
$header.Location = New-Object System.Drawing.Point(20, 18)
$header.Size = New-Object System.Drawing.Size(520, 26)
$header.Font = New-Object System.Drawing.Font('Segoe UI', 13, [System.Drawing.FontStyle]::Bold)
$form.Controls.Add($header)

$subHeader = New-Object System.Windows.Forms.Label
$subHeader.Location = New-Object System.Drawing.Point(20, 46)
$subHeader.Size = New-Object System.Drawing.Size(520, 20)
$subHeader.ForeColor = [System.Drawing.Color]::FromArgb(110, 110, 110)
$form.Controls.Add($subHeader)

$separator = New-Object System.Windows.Forms.Label
$separator.Location = New-Object System.Drawing.Point(0, 76)
$separator.Size = New-Object System.Drawing.Size(580, 1)
$separator.BorderStyle = 'Fixed3D'
$form.Controls.Add($separator)

# --- page 1: agents -----------------------------------------------------
$page1 = New-Object System.Windows.Forms.Panel
$page1.Location = New-Object System.Drawing.Point(0, 86)
$page1.Size = New-Object System.Drawing.Size(580, 290)
$form.Controls.Add($page1)

$checkBoxes = @{}
$y = 6
foreach ($agent in $agents) {
    $cb = New-Object System.Windows.Forms.CheckBox
    $cb.Location = New-Object System.Drawing.Point(28, $y)
    $cb.Size = New-Object System.Drawing.Size(500, 24)
    $cb.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    if ($agent.Installed) {
        $cb.Text = $agent.Title
        $cb.Checked = $true
    } else {
        $cb.Text = "$($agent.Title)  -  nicht gefunden"
        $cb.Enabled = $false
    }
    $page1.Controls.Add($cb)
    $checkBoxes[$agent.Key] = $cb

    $detail = if ($agent.Installed) { $agent.Detail } else { "$($agent.Path) existiert nicht" }
    $page1.Controls.Add((New-Label -Text $detail -X 48 -Y ($y + 24) -Width 480 -Dim $true -Size 8))
    $y += 62
}

$page1.Controls.Add((New-Label -Text 'Nicht ausgewaehlte Programme werden nicht angefasst. Vorhandene Konfigurationen werden vorher gesichert.' -X 28 -Y ($y + 4) -Width 500 -Dim $true -Size 8))

# --- page 2: sounds -----------------------------------------------------
$page2 = New-Object System.Windows.Forms.Panel
$page2.Location = New-Object System.Drawing.Point(0, 86)
$page2.Size = New-Object System.Drawing.Size(580, 290)
$page2.Visible = $false
$form.Controls.Add($page2)

$radios = @{}
$y = 6
foreach ($variant in $variants) {
    $rb = New-Object System.Windows.Forms.RadioButton
    $rb.Location = New-Object System.Drawing.Point(28, $y)
    $rb.Size = New-Object System.Drawing.Size(360, 24)
    $rb.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $rb.Text = $variant.Title
    $rb.Checked = ($variant.Key -eq $currentVariant)
    $page2.Controls.Add($rb)
    $radios[$variant.Key] = $rb

    $play = New-Object System.Windows.Forms.Button
    $play.Location = New-Object System.Drawing.Point(410, ($y - 2))
    $play.Size = New-Object System.Drawing.Size(110, 28)
    $play.Text = 'Anhoeren'
    $play.Tag = $variant.Key
    $play.Add_Click({ Invoke-Preview -Variant $this.Tag -Owner $form })
    $page2.Controls.Add($play)

    $page2.Controls.Add((New-Label -Text $variant.Detail -X 48 -Y ($y + 24) -Width 480 -Dim $true -Size 8))
    $y += 62
}

$page2.Controls.Add((New-Label -Text 'Der Ton fuer "Entscheidung noetig" ist derselbe Klang, nur zweimal angeschlagen.' -X 28 -Y ($y + 4) -Width 500 -Dim $true -Size 8))

# --- page 3: result -----------------------------------------------------
$page3 = New-Object System.Windows.Forms.Panel
$page3.Location = New-Object System.Drawing.Point(0, 86)
$page3.Size = New-Object System.Drawing.Size(580, 290)
$page3.Visible = $false
$form.Controls.Add($page3)

$resultBox = New-Object System.Windows.Forms.TextBox
$resultBox.Location = New-Object System.Drawing.Point(28, 6)
$resultBox.Size = New-Object System.Drawing.Size(500, 250)
$resultBox.Multiline = $true
$resultBox.ReadOnly = $true
$resultBox.ScrollBars = 'Vertical'
$resultBox.BackColor = [System.Drawing.Color]::White
$resultBox.Font = New-Object System.Drawing.Font('Consolas', 9)
$page3.Controls.Add($resultBox)

# --- buttons ------------------------------------------------------------
$btnCancel = New-Object System.Windows.Forms.Button
$btnCancel.Location = New-Object System.Drawing.Point(28, 386)
$btnCancel.Size = New-Object System.Drawing.Size(100, 30)
$btnCancel.Text = 'Abbrechen'
$btnCancel.Add_Click({ $form.Close() })
$form.Controls.Add($btnCancel)

$btnBack = New-Object System.Windows.Forms.Button
$btnBack.Location = New-Object System.Drawing.Point(318, 386)
$btnBack.Size = New-Object System.Drawing.Size(100, 30)
$btnBack.Text = 'Zurueck'
$form.Controls.Add($btnBack)

$btnNext = New-Object System.Windows.Forms.Button
$btnNext.Location = New-Object System.Drawing.Point(428, 386)
$btnNext.Size = New-Object System.Drawing.Size(100, 30)
$btnNext.Text = 'Weiter'
$form.Controls.Add($btnNext)
$form.AcceptButton = $btnNext

$script:page = 1

function Update-Page {
    switch ($script:page) {
        1 {
            $header.Text = 'Wo installieren?'
            $subHeader.Text = 'Schritt 1 von 2  -  Programme auswaehlen'
            $page1.Visible = $true; $page2.Visible = $false; $page3.Visible = $false
            $btnBack.Enabled = $false
            $btnNext.Text = 'Weiter'
            $btnCancel.Visible = $true
        }
        2 {
            $header.Text = 'Signalton'
            $subHeader.Text = 'Schritt 2 von 2  -  Klang auswaehlen und anhoeren'
            $page1.Visible = $false; $page2.Visible = $true; $page3.Visible = $false
            $btnBack.Enabled = $true
            $btnNext.Text = 'Installieren'
            $btnCancel.Visible = $true
        }
        3 {
            $header.Text = 'Fertig'
            $subHeader.Text = 'Ergebnis'
            $page1.Visible = $false; $page2.Visible = $false; $page3.Visible = $true
            $btnBack.Enabled = $false
            $btnNext.Text = 'Schliessen'
            $btnCancel.Visible = $false
        }
    }
}

function Invoke-Install {
    $targets = @()
    foreach ($agent in $agents) {
        if ($checkBoxes[$agent.Key].Enabled -and $checkBoxes[$agent.Key].Checked) { $targets += $agent.Key }
    }
    if ($targets.Count -eq 0) {
        [void][System.Windows.Forms.MessageBox]::Show(
            'Kein Programm ausgewaehlt.', 'agent-notify Setup', 'OK', 'Warning')
        return $false
    }

    $variant = 'chime'
    foreach ($v in $variants) { if ($radios[$v.Key].Checked) { $variant = $v.Key } }

    # Only re-render when the timbre actually changes - it takes a few seconds.
    $needsRender = ($variant -ne $currentVariant) -or
                   -not (Test-Path -LiteralPath (Join-Path $root 'done.wav')) -or
                   -not (Test-Path -LiteralPath (Join-Path $root 'input.wav'))

    $btnNext.Enabled = $false
    $btnBack.Enabled = $false
    $btnNext.Text = 'Laeuft...'
    $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    $form.Refresh()

    try {
        $params = @{ Targets = $targets; Variant = $variant }
        if ($needsRender) { $params['Force'] = $true }
        # *>&1 and not 2>&1: install.ps1 reports via Write-Host, which lands in
        # the information stream and would otherwise never reach the text box.
        $output = & $installer @params *>&1 | Out-String
        $resultBox.Text = ($output -replace "`r?`n", "`r`n").Trim()
    } catch {
        $resultBox.Text = "Fehler bei der Installation:`r`n`r`n$($_.Exception.Message)"
    } finally {
        $form.Cursor = [System.Windows.Forms.Cursors]::Default
        $btnNext.Enabled = $true
    }

    if ($targets -contains 'Codex') {
        $resultBox.Text += "`r`n`r`nCodex muss neu gestartet werden. Claude Code und agy uebernehmen die Hooks bei der naechsten Sitzung."
    }
    return $true
}

$btnBack.Add_Click({
        if ($script:page -gt 1) { $script:page--; Update-Page }
    })

$btnNext.Add_Click({
        switch ($script:page) {
            1 { $script:page = 2; Update-Page }
            2 { if (Invoke-Install) { $script:page = 3; Update-Page } }
            3 { $form.Close() }
        }
    })

Update-Page
[void]$form.ShowDialog()
$form.Dispose()
