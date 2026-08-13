#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [string]$InstallRoot = (Join-Path $env:LOCALAPPDATA 'Programs\CodexProfileManager'),
    [bool]$AddToPath = $true
)

$ErrorActionPreference = 'Stop'
$sourceRoot = [IO.Path]::GetFullPath($PSScriptRoot)
$InstallRoot = [IO.Path]::GetFullPath($InstallRoot).TrimEnd('\')
$pathRoot = [IO.Path]::GetPathRoot($InstallRoot)
if ($InstallRoot.Equals($pathRoot, [StringComparison]::OrdinalIgnoreCase) -or
    $InstallRoot.Equals([IO.Path]::GetFullPath($env:USERPROFILE).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) -or
    $InstallRoot.Equals([IO.Path]::GetFullPath($env:LOCALAPPDATA).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) {
    throw "Unsafe install root: $InstallRoot"
}

$parent = Split-Path -Parent $InstallRoot
$staging = Join-Path $parent ('.CodexProfileManager.installing.' + [guid]::NewGuid().ToString('n'))
$backup = Join-Path $parent ('.CodexProfileManager.previous.' + [guid]::NewGuid().ToString('n'))

if ($PSCmdlet.ShouldProcess($InstallRoot, 'Install Codex Profile Manager')) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
    try {
        New-Item -ItemType Directory -Path $staging -Force | Out-Null
        foreach ($name in @('src', 'docs', 'codex-profiles.cmd', 'uninstall.ps1', 'README.md', 'LICENSE', 'SECURITY.md')) {
            $source = Join-Path $sourceRoot $name
            if (Test-Path -LiteralPath $source) { Copy-Item -LiteralPath $source -Destination $staging -Recurse -Force }
        }
        $bin = Join-Path $staging 'bin'
        New-Item -ItemType Directory -Path $bin -Force | Out-Null
        $shim = @'
@echo off
call "%~dp0..\codex-profiles.cmd" %*
exit /b %errorlevel%
'@
        [IO.File]::WriteAllText((Join-Path $bin 'codex-profiles.cmd'), $shim, (New-Object Text.UTF8Encoding($false)))

        if (Test-Path -LiteralPath $InstallRoot) { [IO.Directory]::Move($InstallRoot, $backup) }
        [IO.Directory]::Move($staging, $InstallRoot)
        if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force }
    } catch {
        if (Test-Path -LiteralPath $backup) {
            if (Test-Path -LiteralPath $InstallRoot) { Remove-Item -LiteralPath $InstallRoot -Recurse -Force }
            [IO.Directory]::Move($backup, $InstallRoot)
        }
        throw
    } finally {
        if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue }
    }

    $binPath = Join-Path $InstallRoot 'bin'
    if ($AddToPath) {
        $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
        $entries = @($userPath -split ';' | Where-Object { $_ })
        if (-not @($entries | Where-Object { $_.TrimEnd('\').Equals($binPath.TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase) }).Count) {
            $newPath = (@($entries) + $binPath) -join ';'
            [Environment]::SetEnvironmentVariable('Path', $newPath, 'User')
        }
    }
    Write-Host "Installed Codex Profile Manager to $InstallRoot" -ForegroundColor Green
    Write-Host 'Open a new terminal and run: codex-profiles' -ForegroundColor Cyan
}
