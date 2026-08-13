function Get-CpmCanonicalPath {
    param([Parameter(Mandatory)][string]$Path)

    if ([string]::IsNullOrWhiteSpace($Path)) {
        throw 'A filesystem path cannot be empty.'
    }

    $fullPath = [IO.Path]::GetFullPath($Path)
    $pathRoot = [IO.Path]::GetPathRoot($fullPath)
    if ($fullPath.Equals($pathRoot, [StringComparison]::OrdinalIgnoreCase)) {
        return $pathRoot
    }

    return $fullPath.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar)
}

function Assert-CpmSafeManagerRoot {
    param([Parameter(Mandatory)][string]$Path)

    $fullPath = Get-CpmCanonicalPath -Path $Path
    $pathRoot = [IO.Path]::GetPathRoot($fullPath)
    if ($fullPath.Equals($pathRoot, [StringComparison]::OrdinalIgnoreCase)) {
        throw "The manager root cannot be a drive or share root: $fullPath"
    }

    foreach ($protectedPath in @($env:USERPROFILE, $env:LOCALAPPDATA, $env:SystemRoot)) {
        if (-not [string]::IsNullOrWhiteSpace($protectedPath)) {
            $protected = Get-CpmCanonicalPath -Path $protectedPath
            if ($fullPath.Equals($protected, [StringComparison]::OrdinalIgnoreCase)) {
                throw "The manager root cannot replace a protected Windows directory: $fullPath"
            }
        }
    }

    return $fullPath
}

function Assert-CpmDescendantPath {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Root
    )

    $fullPath = Get-CpmCanonicalPath -Path $Path
    $fullRoot = Get-CpmCanonicalPath -Path $Root
    $prefix = $fullRoot + [IO.Path]::DirectorySeparatorChar

    if ($fullPath.Equals($fullRoot, [StringComparison]::OrdinalIgnoreCase) -or
        -not $fullPath.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing path outside the manager-owned root: $fullPath"
    }

    return $fullPath
}

function Write-CpmAtomicText {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][AllowEmptyString()][string]$Text
    )

    $fullPath = Get-CpmCanonicalPath -Path $Path
    $parent = Split-Path -Parent $fullPath
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        throw "The destination directory does not exist: $parent"
    }

    $leaf = Split-Path -Leaf $fullPath
    $temporary = Join-Path $parent ('.{0}.tmp.{1}' -f $leaf, [guid]::NewGuid().ToString('n'))
    $backup = Join-Path $parent ('.{0}.bak.{1}' -f $leaf, [guid]::NewGuid().ToString('n'))
    $encoding = New-Object Text.UTF8Encoding($false)

    try {
        [IO.File]::WriteAllText($temporary, $Text, $encoding)
        if (Test-Path -LiteralPath $fullPath -PathType Leaf) {
            [IO.File]::Replace($temporary, $fullPath, $backup, $true)
            Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
        } else {
            [IO.File]::Move($temporary, $fullPath)
        }
    } finally {
        Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
    }
}

function Get-CpmMutexName {
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Scope
    )

    $canonicalRoot = (Get-CpmCanonicalPath -Path $Root).ToLowerInvariant()
    $bytes = [Text.Encoding]::UTF8.GetBytes($canonicalRoot)
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try {
        $hash = $algorithm.ComputeHash($bytes)
    } finally {
        $algorithm.Dispose()
    }

    $rootToken = ([BitConverter]::ToString($hash) -replace '-', '').Substring(0, 16)
    $scopeToken = [regex]::Replace($Scope, '[^A-Za-z0-9.-]', '-')
    return "Local\CodexProfileManager.$rootToken.$scopeToken"
}

function Invoke-CpmWithMutex {
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Scope,
        [Parameter(Mandatory)][scriptblock]$ScriptBlock,
        [int]$TimeoutSeconds = 15
    )

    $name = Get-CpmMutexName -Root $Root -Scope $Scope
    $mutex = New-Object Threading.Mutex($false, $name)
    $acquired = $false

    try {
        try {
            $acquired = $mutex.WaitOne([TimeSpan]::FromSeconds($TimeoutSeconds))
        } catch [Threading.AbandonedMutexException] {
            $acquired = $true
        }

        if (-not $acquired) {
            throw "Timed out waiting for manager lock: $Scope"
        }

        & $ScriptBlock
    } finally {
        if ($acquired) {
            try { $mutex.ReleaseMutex() } catch { }
        }
        $mutex.Dispose()
    }
}

function Assert-CpmNoReparsePoints {
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { return }
    $queue = New-Object 'System.Collections.Generic.Queue[string]'
    $queue.Enqueue((Get-CpmCanonicalPath -Path $Path))
    while ($queue.Count -gt 0) {
        $current = $queue.Dequeue()
        $item = Get-Item -LiteralPath $current -Force
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Refusing a manager-owned tree containing a reparse point: $current"
        }
        if ($item.PSIsContainer) {
            foreach ($child in @(Get-ChildItem -LiteralPath $current -Force -ErrorAction Stop)) {
                if ($child.PSIsContainer) { $queue.Enqueue($child.FullName) }
                elseif (($child.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                    throw "Refusing a manager-owned tree containing a reparse point: $($child.FullName)"
                }
            }
        }
    }
}

function Get-CpmHashOrMissing {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return 'MISSING' }
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Copy-CpmAtomicFile {
    param(
        [Parameter(Mandatory)][string]$Source,
        [Parameter(Mandatory)][string]$Destination,
        [switch]$AllowReplace
    )

    if (-not (Test-Path -LiteralPath $Source -PathType Leaf)) {
        throw "Source file was not found: $Source"
    }
    if ((Get-Item -LiteralPath $Source).Length -le 0) { throw 'Source file is empty.' }
    if ((Test-Path -LiteralPath $Destination) -and -not $AllowReplace) {
        throw "Destination already exists: $Destination"
    }

    $parent = Split-Path -Parent $Destination
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $temporary = Join-Path $parent ('.import.tmp.{0}' -f [guid]::NewGuid().ToString('n'))
    $backup = Join-Path $parent ('.import.bak.{0}' -f [guid]::NewGuid().ToString('n'))
    try {
        Copy-Item -LiteralPath $Source -Destination $temporary -Force
        if ((Get-CpmHashOrMissing -Path $Source) -ne (Get-CpmHashOrMissing -Path $temporary)) {
            throw 'Copied file failed SHA-256 verification.'
        }
        if (Test-Path -LiteralPath $Destination -PathType Leaf) {
            [IO.File]::Replace($temporary, $Destination, $backup, $true)
            Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
        } else {
            [IO.File]::Move($temporary, $Destination)
        }
    } finally {
        Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $backup -Force -ErrorAction SilentlyContinue
    }
}

function ConvertTo-CpmQuotedArgument {
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Value)
    if ($Value -notmatch '[\s"]') { return $Value }
    if ($Value.Contains('"')) { throw 'A command-line argument cannot contain a quote character.' }
    return '"' + $Value + '"'
}

function Set-CpmProcessEnvironment {
    param(
        [Parameter(Mandatory)][Diagnostics.ProcessStartInfo]$StartInfo,
        [hashtable]$Variables,
        [string[]]$RemoveVariables
    )

    foreach ($name in @($RemoveVariables)) {
        if ($name) { [void]$StartInfo.EnvironmentVariables.Remove($name) }
    }
    if ($Variables) {
        foreach ($entry in $Variables.GetEnumerator()) {
            $StartInfo.EnvironmentVariables[[string]$entry.Key] = [string]$entry.Value
        }
    }
}

function New-CpmProcessStartInfo {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string]$Arguments,
        [string]$WorkingDirectory,
        [hashtable]$Environment,
        [string[]]$RemoveEnvironment,
        [switch]$Redirect,
        [switch]$Hidden
    )

    $startInfo = New-Object Diagnostics.ProcessStartInfo
    $startInfo.FileName = $FilePath
    $startInfo.Arguments = [string]$Arguments
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = [bool]$Hidden
    if ($WorkingDirectory) { $startInfo.WorkingDirectory = $WorkingDirectory }
    if ($Redirect) {
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $startInfo.StandardOutputEncoding = [Text.Encoding]::UTF8
        $startInfo.StandardErrorEncoding = [Text.Encoding]::UTF8
    }
    Set-CpmProcessEnvironment -StartInfo $startInfo -Variables $Environment -RemoveVariables $RemoveEnvironment
    return $startInfo
}

function Invoke-CpmCapturedProcess {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string]$Arguments,
        [string]$WorkingDirectory,
        [hashtable]$Environment,
        [string[]]$RemoveEnvironment,
        [int]$TimeoutSeconds = 30
    )

    $startInfo = New-CpmProcessStartInfo -FilePath $FilePath -Arguments $Arguments -WorkingDirectory $WorkingDirectory -Environment $Environment -RemoveEnvironment $RemoveEnvironment -Redirect -Hidden
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $startInfo
    if (-not $process.Start()) { throw "Failed to start: $FilePath" }
    $outputTask = $process.StandardOutput.ReadToEndAsync()
    $errorTask = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
        try { $process.Kill() } catch { }
        throw "Process timed out after $TimeoutSeconds seconds: $FilePath"
    }
    $outputTask.Wait()
    $errorTask.Wait()
    [pscustomobject]@{
        ExitCode = $process.ExitCode
        StandardOutput = $outputTask.Result.Trim()
        StandardError = $errorTask.Result.Trim()
    }
}

function Invoke-CpmInteractiveProcess {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string]$Arguments,
        [string]$WorkingDirectory,
        [hashtable]$Environment,
        [string[]]$RemoveEnvironment
    )

    $startInfo = New-CpmProcessStartInfo -FilePath $FilePath -Arguments $Arguments -WorkingDirectory $WorkingDirectory -Environment $Environment -RemoveEnvironment $RemoveEnvironment
    $process = [Diagnostics.Process]::Start($startInfo)
    if (-not $process) { throw "Failed to start: $FilePath" }
    $process.WaitForExit()
    return $process.ExitCode
}
