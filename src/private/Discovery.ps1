function Get-CpmStorePackage {
    [CmdletBinding()]
    param()

    if ($env:OS -ne 'Windows_NT') { throw 'Codex Desktop package discovery requires Windows.' }

    $package = $null
    if ($PSVersionTable.PSEdition -eq 'Desktop' -and (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) {
        $appx = Get-AppxPackage -Name OpenAI.Codex -ErrorAction SilentlyContinue |
            Sort-Object Version -Descending |
            Select-Object -First 1
        if ($appx) {
            $package = [pscustomobject]@{
                Name = [string]$appx.Name
                Version = $appx.Version.ToString()
                InstallLocation = [string]$appx.InstallLocation
                Architecture = [string]$appx.Architecture
                PackageFullName = [string]$appx.PackageFullName
                Publisher = [string]$appx.Publisher
            }
        }
    } else {
        $windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $helper = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\helpers\Get-CodexPackage.ps1'))
        if (-not (Test-Path -LiteralPath $windowsPowerShell -PathType Leaf)) {
            throw 'Windows PowerShell 5.1 is required for Microsoft Store package discovery.'
        }
        $result = Invoke-CpmCapturedProcess -FilePath $windowsPowerShell -Arguments ("-NoProfile -NonInteractive -ExecutionPolicy Bypass -File {0}" -f (ConvertTo-CpmQuotedArgument $helper)) -TimeoutSeconds 30
        if ($result.ExitCode -eq 0 -and $result.StandardOutput) {
            $package = $result.StandardOutput | ConvertFrom-Json
        }
    }

    if (-not $package) { throw 'The OpenAI.Codex Microsoft Store package was not found for the current user.' }
    if ($package.Name -ne 'OpenAI.Codex') { throw "Unexpected Store package identity: $($package.Name)" }

    $appDirectory = Join-Path ([string]$package.InstallLocation) 'app'
    $desktopCandidates = @('ChatGPT.exe', 'Codex.exe')
    $desktopExe = $null
    foreach ($candidate in $desktopCandidates) {
        $path = Join-Path $appDirectory $candidate
        if (Test-Path -LiteralPath $path -PathType Leaf) { $desktopExe = $path; break }
    }
    if (-not $desktopExe) { throw "No supported desktop executable was found under $appDirectory" }

    $cliCandidates = @(
        (Join-Path $appDirectory 'resources\codex.exe'),
        (Join-Path $appDirectory 'codex.exe')
    )
    $cliExe = @($cliCandidates | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1)
    $signature = Get-AuthenticodeSignature -LiteralPath $desktopExe

    [pscustomobject]@{
        Name = [string]$package.Name
        Version = [string]$package.Version
        Architecture = [string]$package.Architecture
        PackageFullName = [string]$package.PackageFullName
        Publisher = [string]$package.Publisher
        InstallLocation = [string]$package.InstallLocation
        AppDirectory = $appDirectory
        DesktopExe = $desktopExe
        DesktopExecutableName = Split-Path -Leaf $desktopExe
        CliExe = if ($cliExe.Count) { [string]$cliExe[0] } else { '' }
        CliRelativePath = if ($cliExe.Count) { ([string]$cliExe[0]).Substring($appDirectory.Length).TrimStart('\') } else { '' }
        SignatureStatus = [string]$signature.Status
        Signer = if ($signature.SignerCertificate) { [string]$signature.SignerCertificate.Subject } else { '' }
    }
}

function Get-CpmBrowser {
    [CmdletBinding()]
    param()

    $candidates = @(
        @{ Kind='chrome'; Name='Google Chrome'; Exe='chrome.exe'; Paths=@(
            (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'),
            (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe'),
            (Join-Path $env:LOCALAPPDATA 'Google\Chrome\Application\chrome.exe')) },
        @{ Kind='brave'; Name='Brave'; Exe='brave.exe'; Paths=@(
            (Join-Path $env:ProgramFiles 'BraveSoftware\Brave-Browser\Application\brave.exe'),
            (Join-Path ${env:ProgramFiles(x86)} 'BraveSoftware\Brave-Browser\Application\brave.exe'),
            (Join-Path $env:LOCALAPPDATA 'BraveSoftware\Brave-Browser\Application\brave.exe')) },
        @{ Kind='edge'; Name='Microsoft Edge'; Exe='msedge.exe'; Paths=@(
            (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
            (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe')) },
        @{ Kind='firefox'; Name='Mozilla Firefox'; Exe='firefox.exe'; Paths=@(
            (Join-Path $env:ProgramFiles 'Mozilla Firefox\firefox.exe'),
            (Join-Path ${env:ProgramFiles(x86)} 'Mozilla Firefox\firefox.exe')) }
    )

    $results = @()
    foreach ($candidate in $candidates) {
        $registryPaths = @(
            "HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths\$($candidate.Exe)",
            "HKLM:\Software\Microsoft\Windows\CurrentVersion\App Paths\$($candidate.Exe)",
            "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths\$($candidate.Exe)"
        )
        $paths = @($candidate.Paths | Where-Object { $_ })
        foreach ($registryPath in $registryPaths) {
            if (Test-Path -LiteralPath $registryPath) {
                $value = (Get-Item -LiteralPath $registryPath).GetValue('')
                if ($value) { $paths += [string]$value }
            }
        }
        $found = @($paths | Select-Object -Unique | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1)
        if ($found.Count) {
            $results += [pscustomobject]@{
                Kind = $candidate.Kind
                Name = $candidate.Name
                Path = [IO.Path]::GetFullPath([string]$found[0])
            }
        }
    }
    return @($results)
}

function Resolve-CpmCodexCli {
    param([string]$ProfileId, [string]$Root)

    if ($ProfileId) {
        $profile = @(Get-CpmProfile -ProfileId $ProfileId -Root $Root)
        if ($profile.Count -and $profile[0].applicationVersion) {
            $runtime = Get-CpmRuntime -Version ([string]$profile[0].applicationVersion) -Root $Root
            if ($runtime -and $runtime.CliExe -and (Test-Path -LiteralPath $runtime.CliExe -PathType Leaf)) {
                return $runtime.CliExe
            }
        }
    }
    $commands = @(Get-Command codex.exe -All -ErrorAction SilentlyContinue)
    foreach ($command in $commands) {
        if ($command.Source -and (Test-Path -LiteralPath $command.Source -PathType Leaf) -and
            $command.Source -notmatch '(?i)\\Program Files\\WindowsApps\\') {
            return $command.Source
        }
    }
    throw 'An executable Codex CLI was not found. Stage the local Codex runtime first.'
}
