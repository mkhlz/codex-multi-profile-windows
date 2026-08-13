function New-CpmFinding {
    param([string]$Severity, [string]$Code, [string]$Message, [bool]$Repairable = $false, [string]$ProfileId = '')
    [pscustomobject]@{ Severity=$Severity; Code=$Code; Message=$Message; Repairable=$Repairable; ProfileId=$ProfileId }
}

function Get-CpmSystemStatus {
    [CmdletBinding()]
    param([string]$Root)

    $manager = Get-CpmPaths -Root $Root
    $package = $null
    $packageError = ''
    try { $package = Get-CpmStorePackage } catch { $packageError = $_.Exception.Message }
    $profiles = @(Get-CpmProfile -Root $manager.Root)
    $statuses = @($profiles | ForEach-Object { Get-CpmProfileStatus -ProfileId ([string]$_.id) -Root $manager.Root })
    $managedPids = @($statuses | ForEach-Object { @($_.ProcessIds) } | Select-Object -Unique)
    $allDesktop = @(Get-CimInstance Win32_Process -Filter "Name='ChatGPT.exe' OR Name='Codex.exe'" -ErrorAction SilentlyContinue)
    $primaryLike = @($allDesktop | Where-Object { $managedPids -notcontains [int]$_.ProcessId })
    [pscustomobject]@{
        ManagerRoot = $manager.Root
        Shell = if ($PSVersionTable.PSEdition -eq 'Core') { 'PowerShell' } else { 'Windows PowerShell' }
        ShellVersion = $PSVersionTable.PSVersion.ToString()
        IsInteractive = Test-CpmInteractiveConsole
        StorePackage = $package
        StorePackageError = $packageError
        Browsers = @(Get-CpmBrowser)
        Profiles = $statuses
        ManagedProfileCount = $profiles.Count
        RunningManagedCount = @($statuses | Where-Object Running).Count
        PrimaryLikeProcessCount = $primaryLike.Count
        Runtimes = @(Get-CpmRuntime -Root $manager.Root)
    }
}

function Invoke-CpmDoctor {
    [CmdletBinding()]
    param([string]$ProfileId, [string]$Root)

    $manager = Get-CpmPaths -Root $Root
    $findings = @()
    if ($env:OS -eq 'Windows_NT') {
        $findings += New-CpmFinding 'Healthy' 'windows' 'Windows environment detected.'
    } else {
        $findings += New-CpmFinding 'Blocking' 'windows' 'This manager requires Windows.'
    }
    if ($PSVersionTable.PSVersion.Major -ge 5) {
        $findings += New-CpmFinding 'Healthy' 'shell' ("{0} {1} is supported." -f $PSVersionTable.PSEdition, $PSVersionTable.PSVersion)
    } else {
        $findings += New-CpmFinding 'Blocking' 'shell' 'PowerShell 5.1 or newer is required.'
    }
    try {
        $package = Get-CpmStorePackage
        $findings += New-CpmFinding 'Healthy' 'store-package' ("Codex Store package {0} ({1}) detected." -f $package.Version, $package.Architecture)
        if ($package.SignatureStatus -eq 'Valid') {
            $findings += New-CpmFinding 'Healthy' 'signature' 'The installed desktop executable has a valid Authenticode signature.'
        } else {
            $findings += New-CpmFinding 'Blocking' 'signature' ("Installed desktop signature status: {0}." -f $package.SignatureStatus)
        }
    } catch {
        $findings += New-CpmFinding 'Blocking' 'store-package' $_.Exception.Message
    }
    $browsers = @(Get-CpmBrowser)
    if ($browsers.Count) {
        $findings += New-CpmFinding 'Healthy' 'browsers' ("Detected browsers: {0}." -f (($browsers.Name) -join ', '))
    } else {
        $findings += New-CpmFinding 'Informational' 'browsers' 'No supported browser executable was detected; system-default login may still work.'
    }

    $profiles = @(if ($ProfileId) { Get-CpmProfile -ProfileId $ProfileId -Root $manager.Root } else { Get-CpmProfile -Root $manager.Root })
    if ($ProfileId -and $profiles.Count -eq 0) { throw "Managed profile not found: $ProfileId" }
    foreach ($profile in $profiles) {
        $id = [string]$profile.id
        $paths = Get-CpmProfilePaths -ProfileId $id -Root $manager.Root
        if (-not (Test-Path -LiteralPath $paths.CodexHome -PathType Container)) {
            $findings += New-CpmFinding 'Repairable' 'codex-home' 'Codex home is missing.' $true $id
        }
        if (-not (Test-Path -LiteralPath $paths.ElectronData -PathType Container)) {
            $findings += New-CpmFinding 'Repairable' 'electron-data' 'Electron data directory is missing.' $true $id
        }
        if (-not (Test-Path -LiteralPath $paths.Config -PathType Leaf) -or
            (Get-Content -Raw -LiteralPath $paths.Config -ErrorAction SilentlyContinue) -notmatch 'cli_auth_credentials_store\s*=\s*"file"') {
            $findings += New-CpmFinding 'Repairable' 'credential-storage' 'File-backed credential isolation is missing or incorrect.' $true $id
        } else {
            $findings += New-CpmFinding 'Healthy' 'profile-isolation' 'Codex and credential configuration are isolated.' $false $id
        }
        if (-not (Test-Path -LiteralPath $paths.Auth -PathType Leaf)) {
            $findings += New-CpmFinding 'Informational' 'authentication' 'Profile is not authenticated.' $false $id
        }
        if ($profile.applicationVersion) {
            $runtime = @(Get-CpmRuntime -Version ([string]$profile.applicationVersion) -Root $manager.Root | Select-Object -First 1)
            if (-not $runtime -or -not $runtime.Ready) {
                $findings += New-CpmFinding 'Repairable' 'runtime' ("Assigned runtime {0} is missing or invalid." -f $profile.applicationVersion) $true $id
            }
        }
    }

    try {
        $drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($manager.Root))
        if ($drive.AvailableFreeSpace -lt 2GB) {
            $findings += New-CpmFinding 'Repairable' 'disk-space' 'Less than 2 GB of free space is available for runtime staging.'
        } else {
            $findings += New-CpmFinding 'Healthy' 'disk-space' ("{0:N1} GB free on manager drive." -f ($drive.AvailableFreeSpace / 1GB))
        }
    } catch { }
    return $findings
}

function Repair-CpmProfile {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory)][string]$ProfileId,
        [string]$Root,
        [switch]$Shortcut
    )

    $paths = Get-CpmProfilePaths -ProfileId $ProfileId -Root $Root
    if (@(Get-CpmProfile -ProfileId $paths.Id -Root $paths.Manager.Root).Count -eq 0) { throw "Managed profile not found: $($paths.Id)" }
    $actions = @()
    if ($PSCmdlet.ShouldProcess($paths.Id, 'Repair profile-owned directories and configuration')) {
        New-Item -ItemType Directory -Path $paths.CodexHome, $paths.ElectronData, $paths.Logs -Force | Out-Null
        Set-CpmManagedConfig -Paths $paths
        $actions += 'profile-state'
    }
    $profile = @(Get-CpmProfile -ProfileId $paths.Id -Root $paths.Manager.Root)[0]
    if (-not $profile.applicationVersion -or -not @(Get-CpmRuntime -Version ([string]$profile.applicationVersion) -Root $paths.Manager.Root | Where-Object Ready).Count) {
        if ($profile.applicationVersion) {
            $broken = @(Get-CpmRuntime -Version ([string]$profile.applicationVersion) -Root $paths.Manager.Root | Select-Object -First 1)
            if ($broken -and (Test-Path -LiteralPath $broken.Root)) {
                $inUse = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
                    $_.CommandLine -and ([string]$_.CommandLine).ToLowerInvariant().Contains($broken.AppDirectory.ToLowerInvariant())
                }).Count -gt 0
                if ($inUse) { throw "Broken runtime $($profile.applicationVersion) is still in use and cannot be quarantined." }
                if ($PSCmdlet.ShouldProcess($broken.Root, 'Quarantine incomplete runtime before repair')) {
                    $target = Assert-CpmDescendantPath -Path $broken.Root -Root $paths.Manager.VersionsRoot
                    Assert-CpmNoReparsePoints -Path $target
                    New-Item -ItemType Directory -Path $paths.Manager.TrashRoot -Force | Out-Null
                    [IO.Directory]::Move($target, (Join-Path $paths.Manager.TrashRoot ("runtime-{0}-{1}" -f $profile.applicationVersion, [guid]::NewGuid().ToString('n'))))
                    $actions += 'quarantine-runtime'
                }
            }
        }
        $runtime = Install-CpmRuntime -Root $paths.Manager.Root -WhatIf:$WhatIfPreference
        if (-not $WhatIfPreference) {
            Update-CpmProfileRecord -ProfileId $paths.Id -Changes @{ applicationVersion=$runtime.Version } -Root $paths.Manager.Root
            $actions += 'runtime'
        }
    }
    if ($Shortcut) {
        New-CpmShortcut -ProfileId $paths.Id -Root $paths.Manager.Root -WhatIf:$WhatIfPreference | Out-Null
        if (-not $WhatIfPreference) { $actions += 'shortcut' }
    }
    [pscustomobject]@{ ProfileId=$paths.Id; Actions=$actions }
}
