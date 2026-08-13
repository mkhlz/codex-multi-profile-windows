function Read-CpmPause {
    [void](Read-Host 'Press Enter to continue')
}
function Show-CpmProfileTable {
    param([object[]]$Profiles, [string]$Root)
    if (@($Profiles).Count -eq 0) {
        Write-CpmStatusLine Info 'No managed profiles exist yet.'
        return
    }
    Write-Host ''
    Write-Host ('  {0,-20} {1,-18} {2,-12} {3,-12}' -f 'ACCOUNT','PROFILE ID','STATUS','RUNTIME') -ForegroundColor DarkGray
    Write-Host ('  {0}' -f ('-' * 66)) -ForegroundColor DarkGray
    foreach ($profile in $Profiles) {
        $status = Get-CpmProfileStatus -ProfileId ([string]$profile.id) -Root $Root
        $state = if ($status.Running) { 'RUNNING' } elseif ($status.AuthenticationPresent) { 'READY' } else { 'SIGNED OUT' }
        $color = if ($status.Running) { 'Green' } elseif ($status.AuthenticationPresent) { 'Cyan' } else { 'Yellow' }
        $runtime = if ($profile.applicationVersion) { [string]$profile.applicationVersion } else { '-' }
        Write-Host ('  {0,-20} {1,-18} ' -f ([string]$profile.displayName), ([string]$profile.id)) -NoNewline
        Write-Host ('{0,-12}' -f $state) -NoNewline -ForegroundColor $color
        Write-Host (' {0,-12}' -f $runtime) -ForegroundColor DarkGray
    }
}

function Select-CpmProfileInteractive {
    param([string]$Root, [string]$Prompt = 'Select a profile')
    $profiles = @(Get-CpmProfile -Root $Root)
    if ($profiles.Count -eq 0) { throw 'No managed profiles exist.' }
    Write-Host ''
    for ($index = 0; $index -lt $profiles.Count; $index++) {
        Write-CpmMenuItem -Key ($index + 1) -Label ([string]$profiles[$index].displayName) -Hint ([string]$profiles[$index].id)
    }
    $choice = Read-Host $Prompt
    $number = 0
    if (-not [int]::TryParse($choice, [ref]$number) -or $number -lt 1 -or $number -gt $profiles.Count) {
        throw 'Invalid profile selection.'
    }
    return $profiles[$number - 1]
}

function Select-CpmBrowserInteractive {
    $browsers = @(Get-CpmBrowser)
    Write-Host ''
    Write-CpmMenuItem '1' 'System default' 'Codex opens the normal browser flow'
    for ($index = 0; $index -lt $browsers.Count; $index++) {
        Write-CpmMenuItem -Key ($index + 2) -Label $browsers[$index].Name -Hint $browsers[$index].Path
    }
    $choice = Read-Host 'Authentication browser [1]'
    if (-not $choice) { return 'default' }
    $number = 0
    if (-not [int]::TryParse($choice, [ref]$number) -or $number -lt 1 -or $number -gt ($browsers.Count + 1)) {
        throw 'Invalid browser selection.'
    }
    if ($number -eq 1) { return 'default' }
    return [string]$browsers[$number - 2].Kind
}

function Invoke-CpmAddWizard {
    param([string]$Root)
    Write-CpmSection 'Add another account'
    $displayName = Read-Host 'Profile display name'
    if ([string]::IsNullOrWhiteSpace($displayName)) { throw 'The display name cannot be empty.' }
    $suggestedId = ConvertTo-CpmProfileId -Value $displayName
    $profileId = Read-Host "Profile ID [$suggestedId]"
    if (-not $profileId) { $profileId = $suggestedId }
    $profileId = ConvertTo-CpmProfileId -Value $profileId
    $browser = Select-CpmBrowserInteractive

    Write-Host ''
    Write-CpmMenuItem '1' 'Device code' 'Recommended; availability depends on account/workspace settings'
    Write-CpmMenuItem '2' 'Normal browser sign-in' 'Uses the standard localhost callback flow'
    Write-CpmMenuItem '3' 'Import existing login' 'Copies a selected auth.json into the isolated profile'
    Write-CpmMenuItem '4' 'Launch signed out' 'Authenticate later from Codex Desktop'
    $authChoice = Read-Host 'Authentication method [1]'
    if (-not $authChoice) { $authChoice = '1' }
    $authMethod = switch ($authChoice) { '1' {'device'} '2' {'browser'} '3' {'import'} '4' {'none'} default { throw 'Invalid authentication method.' } }

    $paths = Get-CpmProfilePaths -ProfileId $profileId -Root $Root
    Write-CpmSection 'Plan preview'
    Write-Host ("Profile          {0}" -f $displayName)
    Write-Host ("Profile ID       {0}" -f $profileId)
    Write-Host ("Authentication   {0}" -f $authMethod)
    Write-Host ("Browser          {0}" -f $browser)
    Write-Host ("Codex state      {0}" -f $paths.CodexHome) -ForegroundColor DarkGray
    Write-Host ("App state        {0}" -f $paths.ElectronData) -ForegroundColor DarkGray
    $confirm = Read-Host 'Create this isolated profile? [Y/n]'
    if ($confirm -and $confirm -notmatch '^(?i:y|yes)$') { return }

    Show-CpmPulse 'Creating isolated profile'
    $created = New-CpmProfile -DisplayName $displayName -ProfileId $profileId -Browser $browser -Root $Root -Confirm:$false
    Write-CpmStatusLine Ok ("Profile '{0}' created." -f $created.DisplayName)
    if ($authMethod -eq 'import') {
        $source = Read-Host 'Existing Codex home or auth.json path'
        Import-CpmAuthentication -ProfileId $profileId -Source $source -Root $Root -Confirm:$false | Out-Null
        Write-CpmStatusLine Ok 'Authentication imported and verified.'
    } elseif ($authMethod -ne 'none') {
        Write-CpmStatusLine Info 'Codex will now start its isolated sign-in flow.'
        if ($browser -ne 'default') {
            Write-CpmStatusLine Info ("Choose the intended account in {0}; Codex may still open the system-default browser." -f $browser)
        }
        Start-CpmAuthentication -ProfileId $profileId -Method $authMethod -Browser $browser -Root $Root -Confirm:$false | Out-Null
        Write-CpmStatusLine Ok 'Authentication completed.'
    }

    $shortcut = Read-Host 'Create a desktop shortcut? [Y/n]'
    if (-not $shortcut -or $shortcut -match '^(?i:y|yes)$') {
        New-CpmShortcut -ProfileId $profileId -Root $Root -Confirm:$false | Out-Null
        Write-CpmStatusLine Ok 'Desktop shortcut created.'
    }
    $launch = Read-Host 'Launch this account now? [Y/n]'
    if (-not $launch -or $launch -match '^(?i:y|yes)$') {
        Write-CpmStatusLine Info 'The first launch stages a local copy of the installed Codex version and may take several minutes.'
        $result = Start-CpmProfile -ProfileId $profileId -Root $Root -Confirm:$false
        if ($result.Running) { Write-CpmStatusLine Ok 'Isolated Codex Desktop is running.' }
    }
}

function Show-CpmDoctorInteractive {
    param([string]$Root, [string]$ProfileId)
    Show-CpmPulse 'Running read-only diagnostics'
    $findings = @(Invoke-CpmDoctor -ProfileId $ProfileId -Root $Root)
    foreach ($finding in $findings) {
        $kind = switch ($finding.Severity) { 'Healthy' {'Ok'} 'Blocking' {'Error'} 'Repairable' {'Warn'} default {'Info'} }
        $prefix = if ($finding.ProfileId) { "[$($finding.ProfileId)] " } else { '' }
        Write-CpmStatusLine $kind ($prefix + $finding.Message)
    }
}

function Start-CpmWizard {
    [CmdletBinding()]
    param([string]$Root)
    if (-not (Test-CpmInteractiveConsole)) { throw 'The interactive wizard requires an interactive console. Use a CLI command instead.' }
    $manager = Get-CpmPaths -Root $Root

    while ($true) {
        Clear-Host
        Write-CpmBanner -Subtitle ("{0} {1} | {2}" -f $(if ($PSVersionTable.PSEdition -eq 'Core') {'PowerShell'} else {'Windows PowerShell'}), $PSVersionTable.PSVersion, $manager.Root)
        Show-CpmPulse 'Discovering local environment' 3
        $system = Get-CpmSystemStatus -Root $manager.Root
        Write-CpmSection 'Environment'
        if ($system.StorePackage) {
            Write-CpmStatusLine Ok ("Microsoft Store Codex {0} ({1})" -f $system.StorePackage.Version, $system.StorePackage.Architecture)
        } else { Write-CpmStatusLine Error $system.StorePackageError }
        if ($system.PrimaryLikeProcessCount -gt 0) { Write-CpmStatusLine Ok 'Primary or unmanaged Codex appears to be running.' }
        else { Write-CpmStatusLine Info 'Primary or unmanaged Codex is not currently detected.' }
        if ($system.Browsers.Count) { Write-CpmStatusLine Ok ("Browsers: {0}" -f (($system.Browsers.Name) -join ', ')) }
        Write-CpmStatusLine Info ("Managed profiles: {0}; running: {1}" -f $system.ManagedProfileCount, $system.RunningManagedCount)

        Write-CpmSection 'Accounts'
        Show-CpmProfileTable -Profiles @(Get-CpmProfile -Root $manager.Root) -Root $manager.Root
        Write-CpmSection 'Actions'
        Write-CpmMenuItem '1' 'Add another account' 'Create, authenticate, shortcut, and launch'
        Write-CpmMenuItem '2' 'Launch an account' 'Start only the selected profile'
        Write-CpmMenuItem '3' 'View account status' 'Inspect isolation, authentication, and runtime'
        Write-CpmMenuItem '4' 'Stop an account' 'Stop only the selected process tree'
        Write-CpmMenuItem '5' 'Sign in or import login' 'Authenticate an existing profile'
        Write-CpmMenuItem '6' 'Repair an account' 'Restore owned folders, config, runtime, and shortcut'
        Write-CpmMenuItem '7' 'Update managed profiles' 'Stage the newest Store runtime safely'
        Write-CpmMenuItem '8' 'Remove an account' 'Profile-scoped removal with optional backup'
        Write-CpmMenuItem '9' 'Run diagnostics' 'Read-only doctor checks'
        Write-CpmMenuItem '10' 'Create desktop shortcut' 'Create or refresh a profile shortcut'
        Write-CpmMenuItem '0' 'Exit' ''
        Write-Host ''

        $choice = Read-Host 'Choose an action'
        if ($choice -eq '0') { return }
        try {
            switch ($choice) {
                '1' { Invoke-CpmAddWizard -Root $manager.Root }
                '2' {
                    $profile = Select-CpmProfileInteractive -Root $manager.Root
                    $result = Start-CpmProfile -ProfileId ([string]$profile.id) -Root $manager.Root -Confirm:$false
                    Write-CpmStatusLine Ok $(if ($result.Existing) {'That account was already running.'} else {'Account launched successfully.'})
                }
                '3' {
                    $profile = Select-CpmProfileInteractive -Root $manager.Root
                    Get-CpmProfileStatus -ProfileId ([string]$profile.id) -Root $manager.Root | Format-List | Out-Host
                }
                '4' {
                    $profile = Select-CpmProfileInteractive -Root $manager.Root
                    $result = Stop-CpmProfile -ProfileId ([string]$profile.id) -Root $manager.Root -Force -Confirm:$false
                    Write-CpmStatusLine Ok ("Stopped {0} process(es)." -f $result.Stopped)
                }
                '5' {
                    $profile = Select-CpmProfileInteractive -Root $manager.Root
                    Write-CpmMenuItem '1' 'Device code' 'Recommended when enabled'
                    Write-CpmMenuItem '2' 'Normal browser login' ''
                    Write-CpmMenuItem '3' 'Import auth.json' ''
                    $method = Read-Host 'Method'
                    if ($method -eq '3') {
                        $source = Read-Host 'Existing Codex home or auth.json path'
                        Import-CpmAuthentication -ProfileId ([string]$profile.id) -Source $source -Root $manager.Root -Confirm:$false | Out-Null
                    } else {
                        Start-CpmAuthentication -ProfileId ([string]$profile.id) -Method $(if ($method -eq '2') {'browser'} else {'device'}) -Root $manager.Root -Confirm:$false | Out-Null
                    }
                    Write-CpmStatusLine Ok 'Authentication completed.'
                }
                '6' {
                    $profile = Select-CpmProfileInteractive -Root $manager.Root
                    $result = Repair-CpmProfile -ProfileId ([string]$profile.id) -Root $manager.Root -Shortcut -Confirm:$false
                    Write-CpmStatusLine Ok ("Repair actions: {0}" -f ($result.Actions -join ', '))
                }
                '7' {
                    Write-CpmStatusLine Info 'A new runtime is staged beside the current one. Running profiles are never changed.'
                    $result = Update-CpmRuntime -Root $manager.Root -Confirm:$false
                    Write-CpmStatusLine Ok ("Runtime {0} ready; updated profiles: {1}." -f $result.Version, $result.UpdatedProfiles.Count)
                }
                '8' {
                    $profile = Select-CpmProfileInteractive -Root $manager.Root
                    Write-CpmStatusLine Warn ("This targets only: {0}" -f (Get-CpmProfilePaths -ProfileId ([string]$profile.id) -Root $manager.Root).Root)
                    $keep = Read-Host 'Keep a local data backup? [Y/n]'
                    $typed = Read-Host ("Type '{0}' to confirm removal" -f $profile.id)
                    if ($typed -ne [string]$profile.id) { throw 'Confirmation did not match; nothing was removed.' }
                    $result = Remove-CpmProfile -ProfileId ([string]$profile.id) -Root $manager.Root -KeepData:(!$keep -or $keep -match '^(?i:y|yes)$') -Force -Confirm:$false
                    Write-CpmStatusLine Ok $(if ($result.DataRetained) {"Profile removed; backup: $($result.BackupPath)"} else {'Profile and authentication removed.'})
                }
                '9' { Show-CpmDoctorInteractive -Root $manager.Root }
                '10' {
                    $profile = Select-CpmProfileInteractive -Root $manager.Root
                    $shortcut = New-CpmShortcut -ProfileId ([string]$profile.id) -Root $manager.Root -Confirm:$false
                    Write-CpmStatusLine Ok ("Shortcut created: {0}" -f $shortcut)
                }
                default { throw 'Choose one of the displayed actions.' }
            }
        } catch {
            Write-CpmStatusLine Error $_.Exception.Message
        }
        Read-CpmPause
    }
}
