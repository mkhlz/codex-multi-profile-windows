#Requires -Version 5.1
$ErrorActionPreference = 'Stop'

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$sourceRoot = Join-Path $repositoryRoot 'src'
$manifestPath = Join-Path $sourceRoot 'CodexProfileManager.psd1'

$sourceFiles = @(
    Get-ChildItem -LiteralPath $sourceRoot -Recurse -File |
        Where-Object { $_.Extension -in @('.ps1', '.psm1', '.psd1') }
    Get-ChildItem -LiteralPath $repositoryRoot -File |
        Where-Object { $_.Extension -eq '.ps1' }
    Get-ChildItem -LiteralPath $PSScriptRoot -File |
        Where-Object { $_.Extension -eq '.ps1' }
)

foreach ($file in $sourceFiles) {
    $tokens = $null
    $parseErrors = $null
    [void][Management.Automation.Language.Parser]::ParseFile(
        $file.FullName,
        [ref]$tokens,
        [ref]$parseErrors
    )
    if (@($parseErrors).Count -gt 0) {
        throw "Parse failure in $($file.FullName): $($parseErrors[0].Message)"
    }
}

$manifest = Test-ModuleManifest -Path $manifestPath
if ($manifest.Version.ToString() -ne '0.1.0') {
    throw 'Unexpected module version.'
}

Import-Module $manifestPath -Force

$testRoot = Join-Path $env:TEMP ('codex-profile-manager-test-' + [guid]::NewGuid().ToString('n'))
try {
    if ((ConvertTo-CpmProfileId -Value ' Client A ') -ne 'client-a') {
        throw 'Profile ID normalization failed.'
    }

    $broadRootRejected = $false
    try {
        Get-CpmPaths -Root ([IO.Path]::GetPathRoot($env:SystemRoot)) | Out-Null
    } catch {
        $broadRootRejected = $true
    }
    if (-not $broadRootRejected) { throw 'A drive root was accepted as the manager root.' }

    $whatIf = New-CpmProfile -DisplayName 'Dry Run' -Root $testRoot -WhatIf
    if ($whatIf.Created) { throw 'The -WhatIf result was marked as created.' }
    if (Test-Path -LiteralPath $testRoot) { throw '-WhatIf created manager state.' }

    $created = @(
        New-CpmProfile -DisplayName 'Work' -Root $testRoot -Confirm:$false
        New-CpmProfile -DisplayName 'Client A' -Root $testRoot -Confirm:$false
        New-CpmProfile -DisplayName 'Testing' -Root $testRoot -Confirm:$false
    )
    if (@($created | Where-Object { $_.Created }).Count -ne 3) {
        throw 'Not every test profile was created.'
    }

    $profiles = @(Get-CpmProfile -Root $testRoot)
    if ($profiles.Count -ne 3) { throw 'Registry profile count is incorrect.' }

    $status = Get-CpmProfileStatus -ProfileId 'client-a' -Root $testRoot
    if (-not $status.CodexHomeExists -or -not $status.ElectronDataExists -or -not $status.ConfigExists) {
        throw 'The isolated profile directories or config file are missing.'
    }
    if ($status.AuthenticationPresent) {
        throw 'Profile creation unexpectedly created authentication data.'
    }

    $config = Get-Content -Raw -LiteralPath (Join-Path $status.ProfileRoot 'codex-home\config.toml')
    if ($config -notmatch 'cli_auth_credentials_store\s*=\s*"file"') {
        throw 'Managed profiles do not enforce file-backed credential storage.'
    }

    $registryText = Get-Content -Raw -LiteralPath (Join-Path $testRoot 'profiles.json')
    if ($registryText -match '(?i)auth\.json|access.token|refresh.token|api.key') {
        throw 'The public registry appears to contain credential-related data.'
    }

    $duplicateRejected = $false
    try {
        New-CpmProfile -DisplayName 'Work' -Root $testRoot -Confirm:$false | Out-Null
    } catch {
        $duplicateRejected = $true
    }
    if (-not $duplicateRejected) { throw 'Duplicate profiles were not rejected.' }

    $cliPath = Join-Path $sourceRoot 'codex-profiles.ps1'
    $listJson = & $cliPath list -Root $testRoot -Json
    $listedByCli = ConvertFrom-Json -InputObject ($listJson -join [Environment]::NewLine)
    if ($listedByCli.Count -ne 3) {
        throw "The CLI list command did not return one JSON array containing all profiles. Parsed count: $($listedByCli.Count)."
    }

    $statusJson = & $cliPath status client-a -Root $testRoot -Json
    $statusFromCli = $statusJson | ConvertFrom-Json
    if ($statusFromCli.Id -ne 'client-a' -or $statusFromCli.AuthenticationPresent) {
        throw 'The CLI status command returned an unexpected result.'
    }

    $authSeed = Join-Path $testRoot 'test-auth-seed.json'
    [IO.File]::WriteAllText($authSeed, '{"testFixture":true}', (New-Object Text.UTF8Encoding($false)))
    $importedAuth = Import-CpmAuthentication -ProfileId 'client-a' -Source $authSeed -Root $testRoot -Confirm:$false
    $clientAuth = Join-Path $status.ProfileRoot 'codex-home\auth.json'
    if (-not (Test-Path -LiteralPath $clientAuth -PathType Leaf) -or
        (Get-FileHash -LiteralPath $authSeed -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath $clientAuth -Algorithm SHA256).Hash) {
        throw 'Atomic authentication import or SHA-256 verification failed.'
    }
    $occupiedAuthRejected = $false
    try { Import-CpmAuthentication -ProfileId 'client-a' -Source $authSeed -Root $testRoot -Confirm:$false | Out-Null } catch { $occupiedAuthRejected = $true }
    if (-not $occupiedAuthRejected) { throw 'Authentication import overwrote an occupied destination without explicit replacement.' }

    $module = Get-Module CodexProfileManager
    $electronPath = Join-Path $status.ProfileRoot 'electron-user-data'
    $matchTest = & $module {
        param($electronPath)
        $quoted = 'ChatGPT.exe --user-data-dir="{0}" --type=renderer' -f $electronPath
        $wrong = 'ChatGPT.exe --user-data-dir="{0}-other"' -f $electronPath
        (Test-CpmProcessCommandForProfile -CommandLine $quoted -ElectronData $electronPath) -and
            -not (Test-CpmProcessCommandForProfile -CommandLine $wrong -ElectronData $electronPath)
    } $electronPath
    if (-not $matchTest) { throw 'Exact profile process-command matching failed.' }

    $fakeSource = Join-Path $testRoot 'fake-store\app'
    New-Item -ItemType Directory -Path (Join-Path $fakeSource 'resources') -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $fakeSource 'ChatGPT.exe'), 'fake desktop')
    [IO.File]::WriteAllText((Join-Path $fakeSource 'resources\codex.exe'), 'fake cli')
    $fakePackage = [pscustomobject]@{
        Version = '99.1.2.3'
        AppDirectory = $fakeSource
        DesktopExecutableName = 'ChatGPT.exe'
        PackageFullName = 'OpenAI.Codex_Fake_Test'
        Architecture = 'X64'
        SignatureStatus = 'Valid'
    }
    $fakeRuntime = Install-CpmRuntime -Root $testRoot -Package $fakePackage -SkipSignatureCheck -Confirm:$false
    if (-not $fakeRuntime.Ready -or -not (Test-Path -LiteralPath $fakeRuntime.CliExe -PathType Leaf)) {
        throw 'Transactional fake runtime staging failed.'
    }
    & $module { param($root) Update-CpmProfileRecord -ProfileId 'work' -Changes @{ applicationVersion='99.1.2.3' } -Root $root } $testRoot

    $removedWithBackup = Remove-CpmProfile -ProfileId 'work' -Root $testRoot -KeepData -Force -Confirm:$false
    if (-not $removedWithBackup.Removed -or -not (Test-Path -LiteralPath $removedWithBackup.BackupPath -PathType Container)) {
        throw 'Profile removal with retained data backup failed.'
    }
    $testingRoot = (Get-CpmProfileStatus -ProfileId 'testing' -Root $testRoot).ProfileRoot
    $removedPermanent = Remove-CpmProfile -ProfileId 'testing' -Root $testRoot -Force -Confirm:$false
    if (-not $removedPermanent.Removed -or (Test-Path -LiteralPath $testingRoot)) {
        throw 'Permanent profile removal failed.'
    }
    $removedRuntimes = @(Clear-CpmUnusedRuntime -Root $testRoot -Force -Confirm:$false)
    if ($removedRuntimes -notcontains '99.1.2.3') { throw 'Unused runtime cleanup failed.' }

    $installRoot = Join-Path $testRoot 'installed-program'
    & (Join-Path $repositoryRoot 'install.ps1') -InstallRoot $installRoot -AddToPath:$false -Confirm:$false
    if (-not (Test-Path -LiteralPath (Join-Path $installRoot 'bin\codex-profiles.cmd') -PathType Leaf)) {
        throw 'Temporary manager installation failed.'
    }
    & (Join-Path $repositoryRoot 'uninstall.ps1') -InstallRoot $installRoot -ManagerRoot (Join-Path $testRoot 'unused-manager-data') -Confirm:$false
    if (Test-Path -LiteralPath $installRoot) { throw 'Temporary manager uninstall failed.' }

    Write-Output "OK: parsed $($sourceFiles.Count) PowerShell files and validated registry, root safety, isolation paths, atomic authentication import, exact process matching, transactional runtime staging, profile removal, cleanup, install/uninstall, credential configuration, CLI JSON, and -WhatIf."
} finally {
    if (Test-Path -LiteralPath $testRoot) {
        $fullTestRoot = [IO.Path]::GetFullPath($testRoot)
        $fullTempRoot = [IO.Path]::GetFullPath($env:TEMP).TrimEnd('\') + '\'
        if (-not $fullTestRoot.StartsWith($fullTempRoot, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to remove unexpected test path: $fullTestRoot"
        }
        Remove-Item -LiteralPath $fullTestRoot -Recurse -Force
    }
}
