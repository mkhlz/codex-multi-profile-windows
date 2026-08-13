#Requires -Version 5.1
$ErrorActionPreference = 'Stop'
$repositoryRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $repositoryRoot 'src\CodexProfileManager.psd1') -Force

$testRoot = Join-Path $env:TEMP ('codex-profile-manager-real-readonly-' + [guid]::NewGuid().ToString('n'))
try {
    $package = Get-CpmStorePackage
    if ($package.Name -ne 'OpenAI.Codex' -or -not (Test-Path -LiteralPath $package.DesktopExe -PathType Leaf)) {
        throw 'Real Store package discovery returned an unexpected result.'
    }
    if ($package.SignatureStatus -ne 'Valid') { throw 'The real Codex Desktop signature is not valid.' }
    $browsers = @(Get-CpmBrowser)

    New-CpmProfile -DisplayName 'Read-only Test' -Root $testRoot -Confirm:$false | Out-Null
    $authentication = Test-CpmAuthentication -ProfileId 'read-only-test' -Root $testRoot
    if ($authentication.Authenticated -or $authentication.FileCredentialPresent) {
        throw 'A new isolated profile unexpectedly inherited authentication.'
    }
    $findings = @(Invoke-CpmDoctor -ProfileId 'read-only-test' -Root $testRoot)
    if (@($findings | Where-Object Severity -eq 'Blocking').Count) {
        throw 'Read-only doctor reported a blocking finding in the verified environment.'
    }
    Remove-CpmProfile -ProfileId 'read-only-test' -Root $testRoot -Force -Confirm:$false | Out-Null
    Write-Output ("OK: real Store {0}, valid signature, {1} browser(s), empty-profile authentication isolation, and doctor checks passed." -f $package.Version, $browsers.Count)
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
