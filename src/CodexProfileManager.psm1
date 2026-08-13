#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:CpmProductName = 'CodexProfileManager'
$script:CpmSchemaVersion = 1

$privateFiles = @(
    'private\Safety.ps1',
    'private\Console.ps1',
    'private\Registry.ps1',
    'private\Profiles.ps1',
    'private\Discovery.ps1',
    'private\Runtime.ps1',
    'private\Authentication.ps1',
    'private\Processes.ps1',
    'private\Shortcuts.ps1',
    'private\Diagnostics.ps1',
    'private\Lifecycle.ps1',
    'private\Wizard.ps1'
)

foreach ($privateFile in $privateFiles) {
    . (Join-Path $PSScriptRoot $privateFile)
}

Export-ModuleMember -Function @(
    'ConvertTo-CpmProfileId',
    'Get-CpmPaths',
    'Get-CpmRegistry',
    'Get-CpmProfile',
    'Get-CpmProfileStatus',
    'New-CpmProfile',
    'Remove-CpmProfile',
    'Get-CpmStorePackage',
    'Get-CpmBrowser',
    'Get-CpmRuntime',
    'Install-CpmRuntime',
    'Update-CpmRuntime',
    'Clear-CpmUnusedRuntime',
    'Start-CpmAuthentication',
    'Import-CpmAuthentication',
    'Test-CpmAuthentication',
    'Start-CpmProfile',
    'Stop-CpmProfile',
    'New-CpmShortcut',
    'Remove-CpmShortcut',
    'Invoke-CpmDoctor',
    'Repair-CpmProfile',
    'Get-CpmSystemStatus',
    'Start-CpmWizard'
)
