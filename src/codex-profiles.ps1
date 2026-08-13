#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Position = 0)]
    [ValidateSet('', 'add', 'list', 'status', 'launch', 'stop', 'login', 'import', 'doctor', 'repair', 'update', 'remove', 'cleanup', 'shortcut', 'browsers', 'uninstall', 'help')]
    [string]$Command = '',

    [Parameter(Position = 1)]
    [string]$Profile,

    [string]$Name,
    [string]$Id,
    [string]$Root,
    [ValidateSet('device', 'browser', 'api', 'access', 'none')][string]$Auth = 'none',
    [string]$Browser = 'default',
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Color = '#2563EB',
    [string]$Source,
    [switch]$Replace,
    [switch]$KeepData,
    [switch]$CreateShortcut,
    [switch]$RequireAuthentication,
    [switch]$Force,
    [switch]$Json,
    [switch]$NoAnimation
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'CodexProfileManager.psd1') -Force
& (Get-Module CodexProfileManager) { param($value) Set-CpmNoAnimation -Value $value } ([bool]$NoAnimation)

function Write-CpmCliResult {
    param([Parameter(Mandatory)]$InputObject)
    if ($Json) { ConvertTo-Json -InputObject $InputObject -Depth 10 } else { $InputObject }
}

function Assert-CpmProfileArgument {
    if ([string]::IsNullOrWhiteSpace($Profile)) { throw "The '$Command' command requires a profile ID." }
}

switch ($Command.ToLowerInvariant()) {
    '' {
        if ($Json) { throw '-Json requires a non-interactive command.' }
        Start-CpmWizard -Root $Root
    }
    'add' {
        if ([string]::IsNullOrWhiteSpace($Name)) { throw 'The add command requires -Name.' }
        $result = New-CpmProfile -DisplayName $Name -ProfileId $Id -Browser $Browser -Color $Color -Root $Root -Confirm:$false -WhatIf:$WhatIfPreference
        if (-not $WhatIfPreference -and $Auth -ne 'none') {
            Start-CpmAuthentication -ProfileId $result.Id -Method $Auth -Browser $Browser -Root $Root -Confirm:$false | Out-Null
        }
        if (-not $WhatIfPreference -and $CreateShortcut) {
            New-CpmShortcut -ProfileId $result.Id -Root $Root -Confirm:$false | Out-Null
        }
        Write-CpmCliResult -InputObject $result
    }
    'list' { Write-CpmCliResult -InputObject @(Get-CpmProfile -Root $Root) }
    'status' {
        Assert-CpmProfileArgument
        Write-CpmCliResult -InputObject (Get-CpmProfileStatus -ProfileId $Profile -Root $Root)
    }
    'launch' {
        Assert-CpmProfileArgument
        Write-CpmCliResult -InputObject (Start-CpmProfile -ProfileId $Profile -Root $Root -RequireAuthentication:$RequireAuthentication -Confirm:$false -WhatIf:$WhatIfPreference)
    }
    'stop' {
        Assert-CpmProfileArgument
        Write-CpmCliResult -InputObject (Stop-CpmProfile -ProfileId $Profile -Root $Root -Force:$Force -Confirm:$false -WhatIf:$WhatIfPreference)
    }
    'login' {
        Assert-CpmProfileArgument
        if ($Json -and $Auth -in @('device','browser','api','access')) { throw 'Interactive login cannot be combined with -Json.' }
        Write-CpmCliResult -InputObject (Start-CpmAuthentication -ProfileId $Profile -Method $Auth -Browser $Browser -Root $Root -Confirm:$false -WhatIf:$WhatIfPreference)
    }
    'import' {
        Assert-CpmProfileArgument
        if (-not $Source) { throw 'The import command requires -Source.' }
        Write-CpmCliResult -InputObject (Import-CpmAuthentication -ProfileId $Profile -Source $Source -Root $Root -Replace:$Replace -Confirm:$false -WhatIf:$WhatIfPreference)
    }
    'doctor' { Write-CpmCliResult -InputObject @(Invoke-CpmDoctor -ProfileId $Profile -Root $Root) }
    'repair' {
        Assert-CpmProfileArgument
        Write-CpmCliResult -InputObject (Repair-CpmProfile -ProfileId $Profile -Root $Root -Shortcut:$CreateShortcut -Confirm:$false -WhatIf:$WhatIfPreference)
    }
    'update' { Write-CpmCliResult -InputObject (Update-CpmRuntime -Root $Root -Confirm:$false -WhatIf:$WhatIfPreference) }
    'remove' {
        Assert-CpmProfileArgument
        Write-CpmCliResult -InputObject (Remove-CpmProfile -ProfileId $Profile -Root $Root -KeepData:$KeepData -Force:$Force -Confirm:$false -WhatIf:$WhatIfPreference)
    }
    'cleanup' { Write-CpmCliResult -InputObject @(Clear-CpmUnusedRuntime -Root $Root -Force:$Force -Confirm:$false -WhatIf:$WhatIfPreference) }
    'shortcut' {
        Assert-CpmProfileArgument
        Write-CpmCliResult -InputObject (New-CpmShortcut -ProfileId $Profile -Root $Root -Confirm:$false -WhatIf:$WhatIfPreference)
    }
    'browsers' { Write-CpmCliResult -InputObject @(Get-CpmBrowser) }
    'uninstall' {
        $uninstaller = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\uninstall.ps1'))
        if (-not (Test-Path -LiteralPath $uninstaller -PathType Leaf)) { throw 'uninstall.ps1 was not found.' }
        & $uninstaller -RemoveData:$Force -Force:$Force -Confirm:$false -WhatIf:$WhatIfPreference
    }
    'help' {
        @'
Codex Profile Manager for Windows

Interactive:
  codex-profiles

Profiles:
  codex-profiles add -Name "Client A" [-Auth device] [-CreateShortcut]
  codex-profiles list [-Json]
  codex-profiles status <id> [-Json]
  codex-profiles launch <id>
  codex-profiles stop <id> [-Force]
  codex-profiles login <id> -Auth device|browser|api|access
  codex-profiles import <id> -Source <auth.json-or-codex-home>
  codex-profiles remove <id> -Force [-KeepData]

Maintenance:
  codex-profiles doctor [id]
  codex-profiles repair <id> [-CreateShortcut]
  codex-profiles update
  codex-profiles cleanup -Force
  codex-profiles shortcut <id>
  codex-profiles browsers [-Json]

Global switches: -Root, -Json, -NoAnimation, -WhatIf
'@
    }
}
