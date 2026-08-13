function Get-CpmRuntime {
    [CmdletBinding()]
    param(
        [string]$Version,
        [string]$Root
    )

    $manager = Get-CpmPaths -Root $Root
    if ($Version) {
        $versionRoots = @(Join-Path $manager.VersionsRoot $Version)
    } elseif (Test-Path -LiteralPath $manager.VersionsRoot -PathType Container) {
        $versionRoots = @(Get-ChildItem -LiteralPath $manager.VersionsRoot -Directory -Force |
            Where-Object { $_.Name -notmatch '^\.' } | Select-Object -ExpandProperty FullName)
    } else {
        return @()
    }

    $results = foreach ($versionRoot in $versionRoots) {
        $metadataPath = Join-Path $versionRoot 'runtime.json'
        $metadata = $null
        if (Test-Path -LiteralPath $metadataPath -PathType Leaf) {
            try { $metadata = Get-Content -Raw -LiteralPath $metadataPath | ConvertFrom-Json } catch { }
        }
        $appDirectory = Join-Path $versionRoot 'app'
        $desktopName = if ($metadata -and $metadata.desktopExecutableName) { [string]$metadata.desktopExecutableName } else { 'ChatGPT.exe' }
        $desktopExe = Join-Path $appDirectory $desktopName
        if (-not (Test-Path -LiteralPath $desktopExe -PathType Leaf)) {
            $fallback = Join-Path $appDirectory 'Codex.exe'
            if (Test-Path -LiteralPath $fallback -PathType Leaf) { $desktopExe = $fallback }
        }
        $cliRelativePath = if ($metadata -and $metadata.cliRelativePath) { [string]$metadata.cliRelativePath } else { 'resources\codex.exe' }
        $cliExe = Join-Path $appDirectory $cliRelativePath
        [pscustomobject]@{
            Version = Split-Path -Leaf $versionRoot
            Root = $versionRoot
            AppDirectory = $appDirectory
            DesktopExe = $desktopExe
            CliExe = $cliExe
            Metadata = $metadataPath
            Ready = (Test-Path -LiteralPath $desktopExe -PathType Leaf) -and (Test-Path -LiteralPath $metadataPath -PathType Leaf)
            SignatureStatus = if ($metadata) { [string]$metadata.signatureStatus } else { '' }
            SourcePackage = if ($metadata) { [string]$metadata.packageFullName } else { '' }
        }
    }
    return @($results)
}

function Install-CpmRuntime {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [string]$Root,
        $Package,
        [switch]$SkipSignatureCheck
    )

    if (-not $Package) { $Package = Get-CpmStorePackage }
    $version = [string]$Package.Version
    if ($version -notmatch '^[A-Za-z0-9._-]+$') { throw "Unsafe package version: $version" }
    $manager = Get-CpmPaths -Root $Root
    $existing = @(Get-CpmRuntime -Version $version -Root $manager.Root)
    if ($existing.Count -and $existing[0].Ready) { return $existing[0] }
    if ($existing.Count -and (Test-Path -LiteralPath $existing[0].Root)) {
        throw "Runtime $version exists but is incomplete. Run repair before staging it again."
    }

    $targetRoot = Join-Path $manager.VersionsRoot $version
    if (-not $PSCmdlet.ShouldProcess($targetRoot, "Stage Codex Desktop runtime $version")) {
        return [pscustomobject]@{ Version=$version; Root=$targetRoot; Ready=$false; WhatIf=$true }
    }

    Invoke-CpmWithMutex -Root $manager.Root -Scope ("runtime-{0}" -f $version) -TimeoutSeconds 120 -ScriptBlock {
        $again = @(Get-CpmRuntime -Version $version -Root $manager.Root)
        if ($again.Count -and $again[0].Ready) { return $again[0] }

        New-Item -ItemType Directory -Path $manager.VersionsRoot -Force | Out-Null
        $driveRoot = [IO.Path]::GetPathRoot($manager.Root)
        $drive = New-Object IO.DriveInfo($driveRoot)
        $sourceBytes = (Get-ChildItem -LiteralPath $Package.AppDirectory -Recurse -File -Force -ErrorAction Stop |
            Measure-Object -Property Length -Sum).Sum
        $requiredBytes = [int64]$sourceBytes + 500MB
        if ($drive.AvailableFreeSpace -lt $requiredBytes) {
            throw ("Runtime staging requires about {0:N1} GB free; only {1:N1} GB is available." -f ($requiredBytes / 1GB), ($drive.AvailableFreeSpace / 1GB))
        }

        if (-not $SkipSignatureCheck -and [string]$Package.SignatureStatus -ne 'Valid') {
            throw "The installed Codex desktop signature is not valid: $($Package.SignatureStatus)"
        }
        $stagingRoot = Join-Path $manager.VersionsRoot ('.{0}.staging.{1}' -f $version, [guid]::NewGuid().ToString('n'))
        $stagingApp = Join-Path $stagingRoot 'app'
        try {
            New-Item -ItemType Directory -Path $stagingApp -Force | Out-Null
            $arguments = @(
                (ConvertTo-CpmQuotedArgument ([string]$Package.AppDirectory)),
                (ConvertTo-CpmQuotedArgument $stagingApp),
                '/E','/COPY:DAT','/DCOPY:DAT','/XJ','/R:2','/W:1','/NFL','/NDL','/NJH','/NJS','/NC','/NS'
            ) -join ' '
            $startInfo = New-CpmProcessStartInfo -FilePath 'robocopy.exe' -Arguments $arguments -Hidden
            $copyProcess = [Diagnostics.Process]::Start($startInfo)
            if (-not $copyProcess) { throw 'Failed to start robocopy.' }
            Wait-CpmProcessWithSpinner -Process $copyProcess -Message ("Copying Codex Desktop {0}" -f $version)
            if ($copyProcess.ExitCode -gt 7) { throw "Robocopy failed with exit code $($copyProcess.ExitCode)." }

            $desktopExe = Join-Path $stagingApp ([string]$Package.DesktopExecutableName)
            $cliRelativePath = if ($Package.PSObject.Properties.Name -contains 'CliRelativePath' -and $Package.CliRelativePath) { [string]$Package.CliRelativePath } else { 'resources\codex.exe' }
            $cliExe = Join-Path $stagingApp $cliRelativePath
            if (-not (Test-Path -LiteralPath $desktopExe -PathType Leaf)) { throw "Staged desktop executable is missing: $desktopExe" }
            if (-not (Test-Path -LiteralPath $cliExe -PathType Leaf)) { throw "Staged Codex CLI is missing: $cliExe" }
            $signature = Get-AuthenticodeSignature -LiteralPath $desktopExe
            if (-not $SkipSignatureCheck -and [string]$signature.Status -ne 'Valid') {
                throw "The staged desktop signature is not valid: $($signature.Status)"
            }
            $cliValidation = 'skipped'
            if (-not $SkipSignatureCheck) {
                $validationHome = Join-Path $stagingRoot '.validation-codex-home'
                New-Item -ItemType Directory -Path $validationHome -Force | Out-Null
                $validation = Invoke-CpmCapturedProcess -FilePath $cliExe -Arguments '--version' -WorkingDirectory $stagingApp -Environment @{ CODEX_HOME=$validationHome; CODEX_SQLITE_HOME=$validationHome } -RemoveEnvironment (Get-CpmSensitiveEnvironmentNames) -TimeoutSeconds 30
                if ($validation.ExitCode -ne 0) { throw "The staged Codex CLI failed validation with exit code $($validation.ExitCode)." }
                $cliValidation = $validation.StandardOutput
                Remove-Item -LiteralPath $validationHome -Recurse -Force
            }

            $metadata = [ordered]@{
                schemaVersion = 1
                version = $version
                packageFullName = [string]$Package.PackageFullName
                architecture = [string]$Package.Architecture
                desktopExecutableName = [string]$Package.DesktopExecutableName
                cliRelativePath = $cliRelativePath
                signatureStatus = [string]$signature.Status
                cliValidation = $cliValidation
                stagedUtc = [DateTime]::UtcNow.ToString('o')
            }
            Write-CpmAtomicText -Path (Join-Path $stagingRoot 'runtime.json') -Text (($metadata | ConvertTo-Json -Depth 5) + [Environment]::NewLine)
            if (Test-Path -LiteralPath $targetRoot) { throw "Runtime target appeared during staging: $targetRoot" }
            [IO.Directory]::Move($stagingRoot, $targetRoot)
        } finally {
            if (Test-Path -LiteralPath $stagingRoot) {
                $safeStaging = Assert-CpmDescendantPath -Path $stagingRoot -Root $manager.VersionsRoot
                Assert-CpmNoReparsePoints -Path $safeStaging
                Remove-Item -LiteralPath $safeStaging -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        return @(Get-CpmRuntime -Version $version -Root $manager.Root)[0]
    }
}

function Update-CpmRuntime {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param([string]$Root)

    $manager = Get-CpmPaths -Root $Root
    $package = Get-CpmStorePackage
    $runtime = Install-CpmRuntime -Root $manager.Root -Package $package -WhatIf:$WhatIfPreference
    if ($WhatIfPreference) { return $runtime }

    $updated = @()
    $skipped = @()
    foreach ($profile in @(Get-CpmProfile -Root $manager.Root)) {
        $running = @(Get-CpmProfileProcess -ProfileId ([string]$profile.id) -Root $manager.Root).Count -gt 0
        if ($running) { $skipped += [string]$profile.id; continue }
        if ([string]$profile.applicationVersion -ne [string]$package.Version) {
            if ($PSCmdlet.ShouldProcess([string]$profile.id, "Assign runtime $($package.Version)")) {
                Update-CpmProfileRecord -ProfileId ([string]$profile.id) -Changes @{
                    previousApplicationVersion = [string]$profile.applicationVersion
                    applicationVersion = [string]$package.Version
                } -Root $manager.Root
                $updated += [string]$profile.id
            }
        }
    }
    [pscustomobject]@{ Version=[string]$package.Version; RuntimeReady=$runtime.Ready; UpdatedProfiles=$updated; SkippedRunningProfiles=$skipped }
}

function Clear-CpmUnusedRuntime {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param([string]$Root, [switch]$Force)

    if (-not $Force) { throw 'Pass -Force to remove unused runtime versions.' }
    $manager = Get-CpmPaths -Root $Root
    $usedVersions = @((Get-CpmProfile -Root $manager.Root) | ForEach-Object { [string]$_.applicationVersion } | Where-Object { $_ } | Select-Object -Unique)
    $removed = @()
    foreach ($runtime in @(Get-CpmRuntime -Root $manager.Root)) {
        if ($usedVersions -contains $runtime.Version) { continue }
        $commandNeedle = $runtime.AppDirectory.ToLowerInvariant()
        $running = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Where-Object {
            $_.CommandLine -and ([string]$_.CommandLine).ToLowerInvariant().Contains($commandNeedle)
        }).Count -gt 0
        if ($running) { continue }
        $target = Assert-CpmDescendantPath -Path $runtime.Root -Root $manager.VersionsRoot
        Assert-CpmNoReparsePoints -Path $target
        if ($PSCmdlet.ShouldProcess($target, 'Delete unused Codex runtime')) {
            Remove-Item -LiteralPath $target -Recurse -Force
            $removed += $runtime.Version
        }
    }
    return $removed
}
