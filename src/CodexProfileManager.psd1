@{
    RootModule = 'CodexProfileManager.psm1'
    ModuleVersion = '0.1.0'
    GUID = '9e5203f4-68eb-4be1-a3eb-06ed2bb4e2d9'
    Author = 'mkhlz and contributors'
    CompanyName = 'Community project'
    Copyright = '(c) 2026 mkhlz. MIT License.'
    Description = 'Manage isolated Codex Desktop profiles on Windows.'
    PowerShellVersion = '5.1'
    CompatiblePSEditions = @('Desktop', 'Core')
    FunctionsToExport = @(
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
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
    PrivateData = @{
        PSData = @{
            Tags = @('Codex', 'Windows', 'Profiles')
            LicenseUri = 'https://github.com/mkhlz/codex-multi-profile-windows/blob/master/LICENSE'
            ProjectUri = 'https://github.com/mkhlz/codex-multi-profile-windows'
        }
    }
}
