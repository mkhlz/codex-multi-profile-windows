#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
$package = Get-AppxPackage -Name OpenAI.Codex -ErrorAction Stop |
    Sort-Object Version -Descending |
    Select-Object -First 1

if ($package) {
    [pscustomobject]@{
        Name = [string]$package.Name
        Version = $package.Version.ToString()
        InstallLocation = [string]$package.InstallLocation
        Architecture = [string]$package.Architecture
        PackageFullName = [string]$package.PackageFullName
        Publisher = [string]$package.Publisher
    } | ConvertTo-Json -Compress
}
