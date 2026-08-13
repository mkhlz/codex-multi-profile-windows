function Test-CpmProcessCommandForProfile {
    param([string]$CommandLine, [string]$ElectronData)
    if ([string]::IsNullOrWhiteSpace($CommandLine)) { return $false }
    $escaped = [regex]::Escape((Get-CpmCanonicalPath -Path $ElectronData))
    return $CommandLine -match ('(?i)--user-data-dir(?:=|\s+)"?{0}"?(?=\s|$)' -f $escaped)
}

function Get-CpmProfileProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$ProfileId,
        [string]$Root
    )

    $paths = Get-CpmProfilePaths -ProfileId $ProfileId -Root $Root
    @(Get-CimInstance Win32_Process -Filter "Name='ChatGPT.exe' OR Name='Codex.exe'" -ErrorAction SilentlyContinue |
        Where-Object { Test-CpmProcessCommandForProfile -CommandLine ([string]$_.CommandLine) -ElectronData $paths.ElectronData })
}

function Start-CpmRuntimeForProfile {
    param(
        [Parameter(Mandatory)]$Paths,
        [Parameter(Mandatory)]$Runtime,
        [Parameter(Mandatory)][string]$Version,
        [switch]$PassThru
    )

    Set-CpmManagedConfig -Paths $Paths
    $arguments = '--user-data-dir={0}' -f (ConvertTo-CpmQuotedArgument $Paths.ElectronData)
    $startInfo = New-CpmProcessStartInfo -FilePath $Runtime.DesktopExe -Arguments $arguments -WorkingDirectory $Runtime.AppDirectory -Environment (Get-CpmProfileEnvironment -Paths $Paths) -RemoveEnvironment (Get-CpmSensitiveEnvironmentNames)
    $process = [Diagnostics.Process]::Start($startInfo)
    if (-not $process) { throw 'Codex Desktop did not start.' }

    $deadline = [DateTime]::UtcNow.AddSeconds(30)
    $detected = @()
    do {
        Start-Sleep -Milliseconds 400
        $detected = @(Get-CpmProfileProcess -ProfileId $Paths.Id -Root $Paths.Manager.Root)
    } while ($detected.Count -eq 0 -and [DateTime]::UtcNow -lt $deadline)
    if ($detected.Count -eq 0) {
        $message = if ($process.HasExited) { "Codex Desktop exited before profile detection with code $($process.ExitCode)." } else { 'Codex Desktop started but its isolated profile process was not detected within 30 seconds.' }
        if (-not $process.HasExited) { try { $process.Kill() } catch { } }
        throw $message
    }

    $launchUtc = [DateTime]::UtcNow.ToString('o')
    $status = [ordered]@{
        schemaVersion = 1
        profileId = $Paths.Id
        applicationVersion = $Version
        processIds = @($detected.ProcessId)
        launchedUtc = $launchUtc
    }
    Write-CpmAtomicText -Path $Paths.LaunchStatus -Text (($status | ConvertTo-Json -Depth 5) + [Environment]::NewLine)
    Update-CpmProfileRecord -ProfileId $Paths.Id -Changes @{ applicationVersion=$Version; lastLaunchUtc=$launchUtc } -Root $Paths.Manager.Root
    if ($PassThru) { return $process }
    return [pscustomobject]@{ ProfileId=$Paths.Id; Running=$true; Existing=$false; Version=$Version; ProcessIds=@($detected.ProcessId) }
}

function Start-CpmProfile {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory)][string]$ProfileId,
        [string]$Root,
        [switch]$RequireAuthentication,
        [switch]$PassThru
    )

    $paths = Get-CpmProfilePaths -ProfileId $ProfileId -Root $Root
    $profile = @(Get-CpmProfile -ProfileId $paths.Id -Root $paths.Manager.Root)
    if ($profile.Count -eq 0) { throw "Managed profile not found: $($paths.Id)" }

    Invoke-CpmWithMutex -Root $paths.Manager.Root -Scope ("profile-{0}" -f $paths.Id) -TimeoutSeconds 60 -ScriptBlock {
        $existing = @(Get-CpmProfileProcess -ProfileId $paths.Id -Root $paths.Manager.Root)
        if ($existing.Count) {
            return [pscustomobject]@{ ProfileId=$paths.Id; Running=$true; Existing=$true; ProcessIds=@($existing.ProcessId) }
        }
        if ($RequireAuthentication -and -not (Test-Path -LiteralPath $paths.Auth -PathType Leaf)) {
            throw "Profile '$($paths.Id)' is not authenticated. Run the login command first."
        }

        $version = [string]$profile[0].applicationVersion
        $runtime = $null
        if ($version) { $runtime = @(Get-CpmRuntime -Version $version -Root $paths.Manager.Root | Select-Object -First 1) }
        if (-not $runtime -or -not $runtime.Ready) {
            $package = Get-CpmStorePackage
            $runtime = Install-CpmRuntime -Root $paths.Manager.Root -Package $package -WhatIf:$WhatIfPreference
            $version = [string]$package.Version
        }
        if ($WhatIfPreference) { return [pscustomobject]@{ ProfileId=$paths.Id; Running=$false; WhatIf=$true; Version=$version } }
        if (-not $PSCmdlet.ShouldProcess($paths.Id, "Launch Codex Desktop runtime $version")) {
            return [pscustomobject]@{ ProfileId=$paths.Id; Running=$false; WhatIf=$true; Version=$version }
        }

        try {
            return Start-CpmRuntimeForProfile -Paths $paths -Runtime $runtime -Version $version -PassThru:$PassThru
        } catch {
            $launchError = $_.Exception.Message
            $previousVersion = if ($profile[0].PSObject.Properties.Name -contains 'previousApplicationVersion') { [string]$profile[0].previousApplicationVersion } else { '' }
            $previousRuntime = if ($previousVersion -and $previousVersion -ne $version) {
                @(Get-CpmRuntime -Version $previousVersion -Root $paths.Manager.Root | Select-Object -First 1)
            } else { $null }
            if ($previousRuntime -and $previousRuntime.Ready) {
                Update-CpmProfileRecord -ProfileId $paths.Id -Changes @{
                    applicationVersion=$previousVersion
                    lastFailedVersion=$version
                    lastLaunchError=$launchError
                } -Root $paths.Manager.Root
                try {
                    return Start-CpmRuntimeForProfile -Paths $paths -Runtime $previousRuntime -Version $previousVersion -PassThru:$PassThru
                } catch {
                    throw "Runtime $version failed ($launchError); rollback runtime $previousVersion also failed ($($_.Exception.Message))."
                }
            }
            throw
        }
    }
}

function Stop-CpmProfile {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
    param(
        [Parameter(Mandatory)][string]$ProfileId,
        [string]$Root,
        [switch]$Force
    )

    $paths = Get-CpmProfilePaths -ProfileId $ProfileId -Root $Root
    $roots = @(Get-CpmProfileProcess -ProfileId $paths.Id -Root $paths.Manager.Root)
    if ($roots.Count -eq 0) { return [pscustomobject]@{ ProfileId=$paths.Id; Stopped=0; WasRunning=$false } }

    $all = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
    $nodes = @{}
    $queue = New-Object 'System.Collections.Generic.Queue[object]'
    foreach ($rootProcess in $roots) {
        $queue.Enqueue([pscustomobject]@{ Id=[int]$rootProcess.ProcessId; Depth=0 })
    }
    while ($queue.Count -gt 0) {
        $node = $queue.Dequeue()
        if ($nodes.ContainsKey($node.Id)) { continue }
        $nodes[$node.Id] = $node.Depth
        foreach ($child in @($all | Where-Object { [int]$_.ParentProcessId -eq $node.Id })) {
            $queue.Enqueue([pscustomobject]@{ Id=[int]$child.ProcessId; Depth=$node.Depth + 1 })
        }
    }

    $stopped = 0
    $targets = @($nodes.GetEnumerator() | Sort-Object Value -Descending)
    foreach ($target in $targets) {
        if ($PSCmdlet.ShouldProcess("PID $($target.Key)", "Stop only profile '$($paths.Id)' process")) {
            Stop-Process -Id ([int]$target.Key) -Force:$Force -ErrorAction SilentlyContinue
            $stopped++
        }
    }
    [pscustomobject]@{ ProfileId=$paths.Id; Stopped=$stopped; WasRunning=$true }
}
