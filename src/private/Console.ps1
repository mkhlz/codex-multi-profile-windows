$script:CpmNoAnimation = $false

function Test-CpmInteractiveConsole {
    try {
        return -not [Console]::IsOutputRedirected -and -not [Console]::IsInputRedirected
    } catch {
        return $Host.Name -notmatch 'ServerRemoteHost'
    }
}

function Test-CpmUnicodeConsole {
    if ($env:CPM_ASCII -match '^(?i:1|true|yes)$') { return $false }
    if ($env:WT_SESSION) { return $true }
    try { return [Console]::OutputEncoding.CodePage -eq 65001 } catch { return $false }
}

function Test-CpmAnimationEnabled {
    if ($script:CpmNoAnimation) { return $false }
    if ($env:CPM_NO_ANIMATION -match '^(?i:1|true|yes)$') { return $false }
    return Test-CpmInteractiveConsole
}

function Get-CpmSymbol {
    param([ValidateSet('Ok', 'Warn', 'Error', 'Info', 'Arrow', 'Dot')][string]$Name)

    $symbols = if (Test-CpmUnicodeConsole) {
        @{
            Ok = [string][char]0x2713
            Warn = '!'
            Error = [string][char]0x00D7
            Info = 'i'
            Arrow = [string][char]0x203A
            Dot = [string][char]0x2022
        }
    } else {
        @{ Ok = 'OK'; Warn = '!'; Error = 'X'; Info = 'i'; Arrow = '>'; Dot = '*' }
    }
    return $symbols[$Name]
}

function Write-CpmBanner {
    param([string]$Subtitle)

    $line = '=' * 64
    Write-Host $line -ForegroundColor DarkCyan
    Write-Host '  CODEX PROFILE MANAGER FOR WINDOWS' -ForegroundColor Cyan
    if ($Subtitle) { Write-Host ("  {0}" -f $Subtitle) -ForegroundColor DarkGray }
    Write-Host $line -ForegroundColor DarkCyan
}

function Write-CpmSection {
    param([Parameter(Mandatory)][string]$Title)
    Write-Host ''
    Write-Host ("-- {0} --" -f $Title) -ForegroundColor Magenta
}

function Write-CpmStatusLine {
    param(
        [ValidateSet('Ok', 'Warn', 'Error', 'Info')][string]$Kind,
        [Parameter(Mandatory)][string]$Message
    )

    $color = switch ($Kind) {
        'Ok' { 'Green' }
        'Warn' { 'Yellow' }
        'Error' { 'Red' }
        default { 'Cyan' }
    }
    Write-Host ("[{0}] " -f (Get-CpmSymbol -Name $Kind)) -NoNewline -ForegroundColor $color
    Write-Host $Message
}

function Write-CpmMenuItem {
    param([string]$Key, [string]$Label, [string]$Hint)
    Write-Host ("  {0,2}. " -f $Key) -NoNewline -ForegroundColor Cyan
    Write-Host $Label -NoNewline -ForegroundColor White
    if ($Hint) { Write-Host ("  {0}" -f $Hint) -ForegroundColor DarkGray } else { Write-Host '' }
}

function Show-CpmPulse {
    param([string]$Message, [int]$Cycles = 4)
    if (-not (Test-CpmAnimationEnabled)) {
        Write-Host ("{0}..." -f $Message) -ForegroundColor DarkCyan
        return
    }

    $frames = @('.', '..', '...', ' ..', '  .')
    for ($index = 0; $index -lt $Cycles; $index++) {
        Write-Host ("`r{0} {1}   " -f $Message, $frames[$index % $frames.Count]) -NoNewline -ForegroundColor DarkCyan
        Start-Sleep -Milliseconds 90
    }
    Write-Host "`r$(' ' * ([Math]::Min(100, $Message.Length + 12)))`r" -NoNewline
}

function Wait-CpmProcessWithSpinner {
    param(
        [Parameter(Mandatory)][Diagnostics.Process]$Process,
        [Parameter(Mandatory)][string]$Message
    )

    if (-not (Test-CpmAnimationEnabled)) {
        Write-Host ("{0}..." -f $Message) -ForegroundColor DarkCyan
        $Process.WaitForExit()
        return
    }

    $frames = if (Test-CpmUnicodeConsole) {
        @(0x280B,0x2819,0x2839,0x2838,0x283C,0x2834,0x2826,0x2827,0x2807,0x280F) | ForEach-Object { [string][char]$_ }
    } else { @('|','/','-','\') }
    $index = 0
    while (-not $Process.WaitForExit(100)) {
        Write-Host ("`r{0} {1} " -f $frames[$index % $frames.Count], $Message) -NoNewline -ForegroundColor Cyan
        $index++
    }
    Write-Host ("`r{0} {1}" -f (Get-CpmSymbol -Name Ok), $Message) -ForegroundColor Green
}

function Set-CpmNoAnimation {
    param([bool]$Value)
    $script:CpmNoAnimation = $Value
}
