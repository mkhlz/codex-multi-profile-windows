function Get-CpmSensitiveEnvironmentNames {
    @(
        'OPENAI_API_KEY','OPENAI_ORG_ID','OPENAI_PROJECT_ID','OPENAI_BASE_URL',
        'ANTHROPIC_API_KEY','ANTHROPIC_AUTH_TOKEN','ANTHROPIC_BASE_URL',
        'CODEX_ACCESS_TOKEN','CODEX_API_KEY','CODEX_THREAD_ID'
    )
}

function Get-CpmProfileEnvironment {
    param([Parameter(Mandatory)]$Paths)
    @{
        CODEX_HOME = $Paths.CodexHome
        CODEX_SQLITE_HOME = $Paths.CodexHome
        # Compatibility hint used by tested Codex Desktop builds. Electron is
        # independently isolated through the public --user-data-dir argument.
        CODEX_ELECTRON_USER_DATA_PATH = $Paths.ElectronData
        CODEX_PROFILE_MANAGER_ID = $Paths.Id
    }
}

function Test-CpmAuthentication {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ProfileId,
        [string]$Root
    )

    $paths = Get-CpmProfilePaths -ProfileId $ProfileId -Root $Root
    if (@(Get-CpmProfile -ProfileId $paths.Id -Root $paths.Manager.Root).Count -eq 0) {
        throw "Managed profile not found: $($paths.Id)"
    }
    try {
        $cli = Resolve-CpmCodexCli -ProfileId $paths.Id -Root $paths.Manager.Root
    } catch {
        return [pscustomobject]@{
            ProfileId = $paths.Id
            Authenticated = Test-Path -LiteralPath $paths.Auth -PathType Leaf
            FileCredentialPresent = Test-Path -LiteralPath $paths.Auth -PathType Leaf
            Verified = $false
            ExitCode = $null
        }
    }
    $result = Invoke-CpmCapturedProcess -FilePath $cli -Arguments 'login status' -WorkingDirectory (Split-Path -Parent $cli) -Environment (Get-CpmProfileEnvironment -Paths $paths) -RemoveEnvironment (Get-CpmSensitiveEnvironmentNames) -TimeoutSeconds 30
    [pscustomobject]@{
        ProfileId = $paths.Id
        Authenticated = $result.ExitCode -eq 0
        FileCredentialPresent = Test-Path -LiteralPath $paths.Auth -PathType Leaf
        Verified = $true
        ExitCode = $result.ExitCode
    }
}

function Import-CpmAuthentication {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory)][string]$ProfileId,
        [Parameter(Mandatory)][string]$Source,
        [string]$Root,
        [switch]$Replace
    )

    $paths = Get-CpmProfilePaths -ProfileId $ProfileId -Root $Root
    $sourceFile = if (Test-Path -LiteralPath $Source -PathType Container) { Join-Path $Source 'auth.json' } else { $Source }
    if (-not (Test-Path -LiteralPath $sourceFile -PathType Leaf)) { throw "Authentication file was not found: $sourceFile" }
    if ((Test-Path -LiteralPath $paths.Auth) -and -not $Replace) {
        throw 'The destination profile already contains authentication. Use an explicit replace/repair operation.'
    }
    if ($PSCmdlet.ShouldProcess($paths.Id, "Import authentication from $sourceFile")) {
        Copy-CpmAtomicFile -Source $sourceFile -Destination $paths.Auth -AllowReplace:$Replace
        Update-CpmProfileRecord -ProfileId $paths.Id -Changes @{ authMethod='import'; authenticatedUtc=[DateTime]::UtcNow.ToString('o') } -Root $paths.Manager.Root
    }
    return Test-CpmAuthentication -ProfileId $paths.Id -Root $paths.Manager.Root
}

function Invoke-CpmSecretLogin {
    param(
        [Parameter(Mandatory)][string]$Cli,
        [Parameter(Mandatory)][Security.SecureString]$Secret,
        [Parameter(Mandatory)]$Paths,
        [ValidateSet('api','access')][string]$Kind
    )

    $argument = if ($Kind -eq 'api') { 'login --with-api-key' } else { 'login --with-access-token' }
    $startInfo = New-CpmProcessStartInfo -FilePath $Cli -Arguments $argument -WorkingDirectory (Split-Path -Parent $Cli) -Environment (Get-CpmProfileEnvironment -Paths $Paths) -RemoveEnvironment (Get-CpmSensitiveEnvironmentNames)
    $startInfo.RedirectStandardInput = $true
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $startInfo
    $pointer = [IntPtr]::Zero
    try {
        $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secret)
        $plainText = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
        if (-not $process.Start()) { throw 'Failed to start Codex login.' }
        $process.StandardInput.WriteLine($plainText)
        $process.StandardInput.Close()
        $plainText = $null
        $process.WaitForExit()
        return $process.ExitCode
    } finally {
        if ($pointer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
    }
}

function Start-CpmAuthentication {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory)][string]$ProfileId,
        [ValidateSet('device','browser','api','access','none')][string]$Method = 'device',
        [Security.SecureString]$Secret,
        [string]$Browser,
        [string]$Root
    )

    $paths = Get-CpmProfilePaths -ProfileId $ProfileId -Root $Root
    if (@(Get-CpmProfile -ProfileId $paths.Id -Root $paths.Manager.Root).Count -eq 0) {
        throw "Managed profile not found: $($paths.Id)"
    }
    Set-CpmManagedConfig -Paths $paths
    if ($Method -eq 'none') {
        Update-CpmProfileRecord -ProfileId $paths.Id -Changes @{ authMethod='none' } -Root $paths.Manager.Root
        return [pscustomobject]@{ ProfileId=$paths.Id; Authenticated=$false; Method='none' }
    }
    try {
        $cli = Resolve-CpmCodexCli -ProfileId $paths.Id -Root $paths.Manager.Root
    } catch {
        $runtime = Install-CpmRuntime -Root $paths.Manager.Root -WhatIf:$WhatIfPreference
        if ($WhatIfPreference) {
            return [pscustomobject]@{ ProfileId=$paths.Id; Authenticated=$false; Method=$Method; WhatIf=$true }
        }
        Update-CpmProfileRecord -ProfileId $paths.Id -Changes @{ applicationVersion=$runtime.Version } -Root $paths.Manager.Root
        $cli = $runtime.CliExe
    }
    if (-not $PSCmdlet.ShouldProcess($paths.Id, "Authenticate with method '$Method'")) {
        return [pscustomobject]@{ ProfileId=$paths.Id; Authenticated=$false; Method=$Method; WhatIf=$true }
    }

    $exitCode = switch ($Method) {
        'device' {
            Invoke-CpmInteractiveProcess -FilePath $cli -Arguments 'login --device-auth' -WorkingDirectory (Split-Path -Parent $cli) -Environment (Get-CpmProfileEnvironment -Paths $paths) -RemoveEnvironment (Get-CpmSensitiveEnvironmentNames)
        }
        'browser' {
            Invoke-CpmInteractiveProcess -FilePath $cli -Arguments 'login' -WorkingDirectory (Split-Path -Parent $cli) -Environment (Get-CpmProfileEnvironment -Paths $paths) -RemoveEnvironment (Get-CpmSensitiveEnvironmentNames)
        }
        { $_ -in @('api','access') } {
            if (-not $Secret) { $Secret = Read-Host 'Enter the secret (input is hidden)' -AsSecureString }
            Invoke-CpmSecretLogin -Cli $cli -Secret $Secret -Paths $paths -Kind $Method
        }
    }
    if ($exitCode -ne 0) { throw "Codex login exited with code $exitCode." }
    $status = Test-CpmAuthentication -ProfileId $paths.Id -Root $paths.Manager.Root
    if (-not $status.Authenticated) { throw 'Codex did not report an authenticated profile after login.' }
    $changes = @{ authMethod=$Method; authenticatedUtc=[DateTime]::UtcNow.ToString('o') }
    if ($Browser) { $changes.browser = $Browser.ToLowerInvariant() }
    Update-CpmProfileRecord -ProfileId $paths.Id -Changes $changes -Root $paths.Manager.Root
    return $status
}
