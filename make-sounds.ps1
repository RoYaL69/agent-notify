<#
.SYNOPSIS
    Generates the notification sounds used by notify.ps1.

.DESCRIPTION
    Renders short bell-like tones to 16-bit PCM WAV files. Each note is
    additive synthesis: a sine fundamental plus a few decreasing harmonics,
    shaped by a fast attack and an exponential decay. That gives a soft
    glockenspiel timbre instead of the harsh square wave of [Console]::Beep.

    Run once; notify.ps1 plays the resulting files.

.PARAMETER Variant
    Which sound set to render:
      chime  - warm major arpeggio (default)
      glass  - brighter, glassier, wider interval
      marimba- woody, short decay, no high harmonics
#>
[CmdletBinding()]
param(
    [ValidateSet('chime', 'glass', 'marimba')]
    [string]$Variant = 'chime',
    [string]$OutputDirectory = $PSScriptRoot
)

$ErrorActionPreference = 'Stop'

$sampleRate = 44100

# Timbres: harmonic multiplier -> relative amplitude.
$timbres = @{
    chime   = @(@(1.0, 1.00), @(2.0, 0.30), @(3.0, 0.12), @(4.02, 0.05))
    glass   = @(@(1.0, 1.00), @(2.0, 0.45), @(3.01, 0.25), @(5.4, 0.10))
    marimba = @(@(1.0, 1.00), @(2.0, 0.18), @(4.0, 0.04))
}

# Note lists per variant: start time (s), frequency (Hz), decay rate, gain.
$scores = @{
    chime = @{
        # C6 - E6 - G6 rising major triad, last note rings out.
        done  = @(
            @{ t = 0.00; f = 1046.50; d = 6.0; g = 0.85 },
            @{ t = 0.10; f = 1318.51; d = 6.0; g = 0.90 },
            @{ t = 0.20; f = 1567.98; d = 3.6; g = 1.00 },
            @{ t = 0.20; f = 2093.00; d = 4.2; g = 0.35 }
        )
        # Rising fourth, played twice - polite but noticeable.
        input = @(
            @{ t = 0.00; f = 1174.66; d = 7.0; g = 0.80 },
            @{ t = 0.13; f = 1567.98; d = 5.0; g = 0.95 },
            @{ t = 0.42; f = 1174.66; d = 7.0; g = 0.80 },
            @{ t = 0.55; f = 1567.98; d = 4.4; g = 0.95 }
        )
    }
    glass = @{
        done  = @(
            @{ t = 0.00; f = 1318.51; d = 5.5; g = 0.80 },
            @{ t = 0.11; f = 1760.00; d = 5.5; g = 0.85 },
            @{ t = 0.22; f = 2637.02; d = 2.2; g = 1.00 }
        )
        input = @(
            @{ t = 0.00; f = 1760.00; d = 6.0; g = 0.85 },
            @{ t = 0.15; f = 2349.32; d = 3.2; g = 1.00 },
            @{ t = 0.48; f = 1760.00; d = 6.0; g = 0.85 },
            @{ t = 0.63; f = 2349.32; d = 2.6; g = 1.00 }
        )
    }
    marimba = @{
        done  = @(
            @{ t = 0.00; f = 783.99; d = 9.0; g = 0.85 },
            @{ t = 0.09; f = 987.77; d = 9.0; g = 0.90 },
            @{ t = 0.18; f = 1174.66; d = 6.0; g = 1.00 }
        )
        input = @(
            @{ t = 0.00; f = 880.00; d = 10.0; g = 0.90 },
            @{ t = 0.12; f = 1174.66; d = 7.0; g = 1.00 },
            @{ t = 0.36; f = 880.00; d = 10.0; g = 0.90 },
            @{ t = 0.48; f = 1174.66; d = 6.0; g = 1.00 }
        )
    }
}

function New-ToneBuffer {
    param(
        [array]$Notes,
        [array]$Partials,
        [double]$Tail = 0.12
    )

    # 4 time constants is ~ -35 dB: inaudible, but nothing gets cut off.
    $length = 0.0
    foreach ($n in $Notes) {
        $end = $n.t + (4.0 / $n.d)
        if ($end -gt $length) { $length = $end }
    }
    $total = [int](($length + $Tail) * $sampleRate)
    $buffer = New-Object 'double[]' $total

    $attack = [int](0.004 * $sampleRate)   # 4 ms fade-in kills the click
    $twoPi = 2.0 * [Math]::PI

    foreach ($note in $Notes) {
        $start = [int]($note.t * $sampleRate)
        $count = [int]((4.0 / $note.d) * $sampleRate)
        if ($start + $count -gt $total) { $count = $total - $start }

        for ($i = 0; $i -lt $count; $i++) {
            $t = $i / $sampleRate
            $env = [Math]::Exp(-$note.d * $t)
            if ($i -lt $attack) { $env *= ($i / $attack) }

            $sample = 0.0
            foreach ($p in $Partials) {
                # Higher harmonics fade faster - that is what makes it sound
                # struck rather than synthetic.
                $sample += $p[1] * [Math]::Exp(-0.5 * $p[0] * $note.d * $t) * [Math]::Sin($twoPi * $note.f * $p[0] * $t)
            }
            $buffer[$start + $i] += $sample * $env * $note.g
        }
    }

    return $buffer
}

function Write-WavFile {
    param([double[]]$Buffer, [string]$Path)

    $peak = 0.0
    foreach ($v in $Buffer) { $a = [Math]::Abs($v); if ($a -gt $peak) { $peak = $a } }
    if ($peak -le 0) { $peak = 1.0 }
    $scale = (0.72 / $peak) * 32767.0   # headroom, notifications should not shout

    $count = $Buffer.Length
    $stream = New-Object System.IO.MemoryStream
    $writer = New-Object System.IO.BinaryWriter $stream
    try {
        $dataBytes = $count * 2
        $writer.Write([char[]]'RIFF')
        $writer.Write([int](36 + $dataBytes))
        $writer.Write([char[]]'WAVE')
        $writer.Write([char[]]'fmt ')
        $writer.Write([int]16)
        $writer.Write([int16]1)              # PCM
        $writer.Write([int16]1)              # mono
        $writer.Write([int]$sampleRate)
        $writer.Write([int]($sampleRate * 2))
        $writer.Write([int16]2)
        $writer.Write([int16]16)
        $writer.Write([char[]]'data')
        $writer.Write([int]$dataBytes)

        for ($i = 0; $i -lt $count; $i++) {
            $v = [int][Math]::Round($Buffer[$i] * $scale)
            if ($v -gt 32767) { $v = 32767 } elseif ($v -lt -32768) { $v = -32768 }
            $writer.Write([int16]$v)
        }
        $writer.Flush()
        [System.IO.File]::WriteAllBytes($Path, $stream.ToArray())
    } finally {
        $writer.Dispose()
        $stream.Dispose()
    }
}

$partials = $timbres[$Variant]
foreach ($kind in 'done', 'input') {
    $path = Join-Path $OutputDirectory "$kind.wav"
    $buffer = New-ToneBuffer -Notes $scores[$Variant][$kind] -Partials $partials
    Write-WavFile -Buffer $buffer -Path $path
    Write-Host "wrote $path ($Variant, $([Math]::Round($buffer.Length / $sampleRate, 2))s)"
}

[System.IO.File]::WriteAllText((Join-Path $OutputDirectory 'sound-variant.txt'), $Variant)
