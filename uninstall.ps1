#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
param(
    [string]$InstallRoot = (Join-Path $env:LOCALAPPDATA 'Programs\CodexProfileManager'),
    [string]$ManagerRoot = (Join-Path $env:LOCALAPPDATA 'CodexProfileManager'),
    [switch]$RemoveData,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$InstallRoot = [IO.Path]::GetFullPath($InstallRoot).TrimEnd('\')
$ManagerRoot = [IO.Path]::GetFullPath($ManagerRoot).TrimEnd('\')

function Assert-UninstallTarget {
    param([string]$Path)
    $root = [IO.Path]::GetPathRoot($Path)
    if ($Path.Equals($root, [StringComparison]::OrdinalIgnoreCase) -or
        $Path.Equals([IO.Path]::GetFullPath($env:USERPROFILE).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) -or
        $Path.Equals([IO.Path]::GetFullPath($env:LOCALAPPDATA).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) {
        throw "Unsafe uninstall target: $Path"
    }
}

function Assert-NoReparseTree {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $queue = New-Object 'System.Collections.Generic.Queue[string]'
    $queue.Enqueue($Path)
    while ($queue.Count -gt 0) {
        $current = $queue.Dequeue()
        $item = Get-Item -LiteralPath $current -Force
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Refusing reparse point during uninstall: $current" }
        if ($item.PSIsContainer) {
            foreach ($child in @(Get-ChildItem -LiteralPath $current -Force)) {
                if (($child.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw "Refusing reparse point during uninstall: $($child.FullName)" }
                if ($child.PSIsContainer) { $queue.Enqueue($child.FullName) }
            }
        }
    }
}

Assert-UninstallTarget $InstallRoot
Assert-UninstallTarget $ManagerRoot
if ($RemoveData -and -not $Force) { throw 'Pass -Force to remove all profiles, authentication, and runtime data.' }

if ($RemoveData -and (Test-Path -LiteralPath $ManagerRoot)) {
    $module = Join-Path $InstallRoot 'src\CodexProfileManager.psd1'
    if (Test-Path -LiteralPath $module) {
        Import-Module $module -Force
        foreach ($profile in @(Get-CpmProfile -Root $ManagerRoot)) {
            Stop-CpmProfile -ProfileId ([string]$profile.id) -Root $ManagerRoot -Force -Confirm:$false -WhatIf:$WhatIfPreference | Out-Null
        }
    }
    if ($PSCmdlet.ShouldProcess($ManagerRoot, 'Remove all manager profiles, authentication, runtimes, logs, and backups')) {
        Assert-NoReparseTree $ManagerRoot
        Remove-Item -LiteralPath $ManagerRoot -Recurse -Force
    }
}

$binPath = Join-Path $InstallRoot 'bin'
$userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
$entries = @($userPath -split ';' | Where-Object {
    $_ -and -not $_.TrimEnd('\').Equals($binPath.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)
})
if ($PSCmdlet.ShouldProcess('User PATH', 'Remove Codex Profile Manager bin directory')) {
    [Environment]::SetEnvironmentVariable('Path', ($entries -join ';'), 'User')
}
if (Test-Path -LiteralPath $InstallRoot) {
    if ($PSCmdlet.ShouldProcess($InstallRoot, 'Remove installed manager program files')) {
        Assert-NoReparseTree $InstallRoot
        Remove-Item -LiteralPath $InstallRoot -Recurse -Force
    }
}
Write-Host 'Codex Profile Manager was uninstalled.' -ForegroundColor Green
if (-not $RemoveData) { Write-Host "Profile data was retained at $ManagerRoot" -ForegroundColor Yellow }
