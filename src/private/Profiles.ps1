function ConvertTo-CpmProfileId {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Value)

    $profileId = $Value.Trim().ToLowerInvariant()
    $profileId = [regex]::Replace($profileId, '[^a-z0-9]+', '-')
    $profileId = $profileId.Trim('-')

    if ([string]::IsNullOrWhiteSpace($profileId)) {
        throw 'A profile ID must contain at least one ASCII letter or number.'
    }
    if ($profileId.Length -gt 48) {
        throw 'A profile ID cannot exceed 48 characters.'
    }
    if ($profileId -notmatch '^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$') {
        throw "Invalid profile ID: $profileId"
    }

    return $profileId
}

function Get-CpmPaths {
    [CmdletBinding()]
    param([string]$Root)

    if ([string]::IsNullOrWhiteSpace($Root)) {
        if ([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
            throw 'LOCALAPPDATA is unavailable. Supply an explicit manager root.'
        }
        $Root = Join-Path $env:LOCALAPPDATA $script:CpmProductName
    }

    $managerRoot = Assert-CpmSafeManagerRoot -Path $Root
    $profilesRoot = Join-Path $managerRoot 'profiles'
    $versionsRoot = Join-Path $managerRoot 'versions'

    [pscustomobject]@{
        Root = $managerRoot
        Registry = Join-Path $managerRoot 'profiles.json'
        ProfilesRoot = $profilesRoot
        VersionsRoot = $versionsRoot
        LogsRoot = Join-Path $managerRoot 'logs'
        TrashRoot = Join-Path $managerRoot 'trash'
        BackupsRoot = Join-Path $managerRoot 'backups'
        Settings = Join-Path $managerRoot 'settings.json'
    }
}

function Get-CpmProfilePaths {
    param(
        [Parameter(Mandatory)][string]$ProfileId,
        [string]$Root
    )

    $id = ConvertTo-CpmProfileId -Value $ProfileId
    $manager = Get-CpmPaths -Root $Root
    $profileRoot = Assert-CpmDescendantPath -Path (Join-Path $manager.ProfilesRoot $id) -Root $manager.ProfilesRoot

    [pscustomobject]@{
        Id = $id
        Root = $profileRoot
        CodexHome = Join-Path $profileRoot 'codex-home'
        ElectronData = Join-Path $profileRoot 'electron-user-data'
        Metadata = Join-Path $profileRoot 'profile.json'
        Config = Join-Path (Join-Path $profileRoot 'codex-home') 'config.toml'
        Auth = Join-Path (Join-Path $profileRoot 'codex-home') 'auth.json'
        Logs = Join-Path $profileRoot 'logs'
        LaunchStatus = Join-Path $profileRoot 'launch-status.json'
        Manager = $manager
    }
}

function Set-CpmManagedConfig {
    param([Parameter(Mandatory)]$Paths)

    $requiredLine = 'cli_auth_credentials_store = "file"'
    $text = if (Test-Path -LiteralPath $Paths.Config -PathType Leaf) {
        Get-Content -Raw -LiteralPath $Paths.Config
    } else { '' }

    if ($text -match '(?m)^\s*cli_auth_credentials_store\s*=') {
        $text = [regex]::Replace($text, '(?m)^\s*cli_auth_credentials_store\s*=.*$', $requiredLine)
    } else {
        $header = @(
            '# Managed by Codex Profile Manager for Windows.',
            '# File storage keeps credentials inside this profile-specific CODEX_HOME.',
            $requiredLine,
            ''
        ) -join [Environment]::NewLine
        $text = $header + $text
    }
    if (-not $text.EndsWith([Environment]::NewLine)) { $text += [Environment]::NewLine }
    Write-CpmAtomicText -Path $Paths.Config -Text $text
}

function Update-CpmProfileRecord {
    param(
        [Parameter(Mandatory)][string]$ProfileId,
        [Parameter(Mandatory)][hashtable]$Changes,
        [string]$Root
    )

    $paths = Get-CpmProfilePaths -ProfileId $ProfileId -Root $Root
    Invoke-CpmWithMutex -Root $paths.Manager.Root -Scope 'registry' -ScriptBlock {
        $registry = Get-CpmRegistry -Root $paths.Manager.Root
        $profile = @($registry.profiles | Where-Object { [string]$_.id -eq $paths.Id })
        if ($profile.Count -ne 1) { throw "Managed profile not found: $($paths.Id)" }
        foreach ($entry in $Changes.GetEnumerator()) {
            if ($profile[0].PSObject.Properties.Name -contains [string]$entry.Key) {
                $profile[0].PSObject.Properties[[string]$entry.Key].Value = $entry.Value
            } else {
                $profile[0] | Add-Member -NotePropertyName ([string]$entry.Key) -NotePropertyValue $entry.Value
            }
        }
        Save-CpmRegistry -Registry $registry -Paths $paths.Manager

        $metadata = if (Test-Path -LiteralPath $paths.Metadata -PathType Leaf) {
            Get-Content -Raw -LiteralPath $paths.Metadata | ConvertFrom-Json
        } else {
            [pscustomobject]@{ schemaVersion = $script:CpmSchemaVersion; id = $paths.Id }
        }
        foreach ($entry in $Changes.GetEnumerator()) {
            if ($metadata.PSObject.Properties.Name -contains [string]$entry.Key) {
                $metadata.PSObject.Properties[[string]$entry.Key].Value = $entry.Value
            } else {
                $metadata | Add-Member -NotePropertyName ([string]$entry.Key) -NotePropertyValue $entry.Value
            }
        }
        Write-CpmAtomicText -Path $paths.Metadata -Text (($metadata | ConvertTo-Json -Depth 8) + [Environment]::NewLine)
    }
}

function Get-CpmProfile {
    [CmdletBinding()]
    param(
        [string]$ProfileId,
        [string]$Root
    )

    $registry = Get-CpmRegistry -Root $Root
    $profiles = @($registry.profiles)

    if (-not [string]::IsNullOrWhiteSpace($ProfileId)) {
        $id = ConvertTo-CpmProfileId -Value $ProfileId
        $profiles = @($profiles | Where-Object { [string]$_.id -eq $id })
    }

    return @($profiles | Sort-Object displayName)
}

function New-CpmProfile {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory)][ValidateLength(1, 80)][string]$DisplayName,
        [string]$ProfileId,
        [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Color = '#2563EB',
        [string]$Browser = 'default',
        [string]$Root
    )

    $display = $DisplayName.Trim()
    if ([string]::IsNullOrWhiteSpace($display)) {
        throw 'A profile display name cannot be empty.'
    }
    if ($display -match '[\x00-\x1F\x7F]') {
        throw 'A profile display name cannot contain control characters.'
    }

    $id = if ([string]::IsNullOrWhiteSpace($ProfileId)) {
        ConvertTo-CpmProfileId -Value $display
    } else {
        ConvertTo-CpmProfileId -Value $ProfileId
    }

    $paths = Get-CpmProfilePaths -ProfileId $id -Root $Root
    $createdUtc = [DateTime]::UtcNow.ToString('o')
    $result = [pscustomobject]@{
        Id = $id
        DisplayName = $display
        ProfileRoot = $paths.Root
        CodexHome = $paths.CodexHome
        ElectronData = $paths.ElectronData
        CreatedUtc = $createdUtc
        Created = $false
    }

    if (-not $PSCmdlet.ShouldProcess($paths.Root, "Create isolated Codex profile '$display'")) {
        return $result
    }

    Invoke-CpmWithMutex -Root $paths.Manager.Root -Scope 'registry' -ScriptBlock {
        $registry = Get-CpmRegistry -Root $paths.Manager.Root
        $duplicate = @($registry.profiles | Where-Object {
            [string]$_.id -eq $id -or
            ([string]$_.displayName).Equals($display, [StringComparison]::OrdinalIgnoreCase)
        })
        if ($duplicate.Count -gt 0) {
            throw "A managed profile already uses the ID or display name '$display'."
        }
        if (Test-Path -LiteralPath $paths.Root) {
            throw "The profile directory already exists but is not registered: $($paths.Root)"
        }

        $createdProfileRoot = $false
        try {
            New-Item -ItemType Directory -Path $paths.CodexHome -Force | Out-Null
            $createdProfileRoot = $true
            New-Item -ItemType Directory -Path $paths.ElectronData -Force | Out-Null
            New-Item -ItemType Directory -Path $paths.Logs -Force | Out-Null
            Set-CpmManagedConfig -Paths $paths

            $metadata = [ordered]@{
                schemaVersion = $script:CpmSchemaVersion
                id = $id
                displayName = $display
                createdUtc = $createdUtc
                managed = $true
                color = $Color.ToUpperInvariant()
                browser = $Browser.ToLowerInvariant()
                authMethod = 'none'
                applicationVersion = $null
            }
            Write-CpmAtomicText -Path $paths.Metadata -Text (($metadata | ConvertTo-Json -Depth 5) + [Environment]::NewLine)

            $registry.profiles = @($registry.profiles) + [pscustomobject]@{
                id = $id
                displayName = $display
                createdUtc = $createdUtc
                managed = $true
                color = $Color.ToUpperInvariant()
                browser = $Browser.ToLowerInvariant()
                authMethod = 'none'
                applicationVersion = $null
            }
            Save-CpmRegistry -Registry $registry -Paths $paths.Manager
        } catch {
            if ($createdProfileRoot -and (Test-Path -LiteralPath $paths.Root)) {
                $rollbackTarget = Assert-CpmDescendantPath -Path $paths.Root -Root $paths.Manager.ProfilesRoot
                Remove-Item -LiteralPath $rollbackTarget -Recurse -Force -ErrorAction SilentlyContinue
            }
            throw
        }
    }

    $result.Created = $true
    return $result
}

function Get-CpmProfileStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ProfileId,
        [string]$Root
    )

    $profile = @(Get-CpmProfile -ProfileId $ProfileId -Root $Root)
    if ($profile.Count -eq 0) {
        throw "Managed profile not found: $ProfileId"
    }

    $paths = Get-CpmProfilePaths -ProfileId ([string]$profile[0].id) -Root $Root
    $processes = @(Get-CpmProfileProcess -ProfileId $paths.Id -Root $paths.Manager.Root)
    $runtime = $null
    if ($profile[0].applicationVersion) {
        $runtime = Get-CpmRuntime -Version ([string]$profile[0].applicationVersion) -Root $paths.Manager.Root
    }
    [pscustomobject]@{
        Id = [string]$profile[0].id
        DisplayName = [string]$profile[0].displayName
        CreatedUtc = [string]$profile[0].createdUtc
        ApplicationVersion = [string]$profile[0].applicationVersion
        ProfileRoot = $paths.Root
        CodexHomeExists = Test-Path -LiteralPath $paths.CodexHome -PathType Container
        ElectronDataExists = Test-Path -LiteralPath $paths.ElectronData -PathType Container
        ConfigExists = Test-Path -LiteralPath $paths.Config -PathType Leaf
        AuthenticationPresent = Test-Path -LiteralPath $paths.Auth -PathType Leaf
        AuthMethod = if ($profile[0].PSObject.Properties.Name -contains 'authMethod') { [string]$profile[0].authMethod } else { '' }
        Browser = if ($profile[0].PSObject.Properties.Name -contains 'browser') { [string]$profile[0].browser } else { 'default' }
        Running = $processes.Count -gt 0
        ProcessIds = @($processes | Select-Object -ExpandProperty ProcessId)
        RuntimeReady = $null -ne $runtime -and $runtime.Ready
        RuntimeStatus = if ($null -eq $runtime) { 'Not assigned' } elseif ($runtime.Ready) { 'Ready' } else { 'Missing or invalid' }
    }
}
