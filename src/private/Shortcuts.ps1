function Get-CpmLauncherCommand {
    $installed = Join-Path $env:LOCALAPPDATA 'Programs\CodexProfileManager\bin\codex-profiles.cmd'
    if (Test-Path -LiteralPath $installed -PathType Leaf) { return $installed }
    $repository = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\codex-profiles.cmd'))
    if (Test-Path -LiteralPath $repository -PathType Leaf) { return $repository }
    return ''
}
function New-CpmShortcut {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)][string]$ProfileId,
        [string]$Root,
        [string]$DisplayName
    )

    $profile = @(Get-CpmProfile -ProfileId $ProfileId -Root $Root)
    if ($profile.Count -eq 0) { throw "Managed profile not found: $ProfileId" }
    if (-not $DisplayName) { $DisplayName = "Codex $($profile[0].displayName)" }
    $invalid = [IO.Path]::GetInvalidFileNameChars()
    foreach ($character in $invalid) { $DisplayName = $DisplayName.Replace([string]$character, '-') }
    $shortcutPath = Join-Path ([Environment]::GetFolderPath('Desktop')) ($DisplayName + '.lnk')
    $launcher = Get-CpmLauncherCommand
    if (-not $launcher) { throw 'The manager launcher command could not be located.' }

    if ($PSCmdlet.ShouldProcess($shortcutPath, "Create shortcut for profile '$ProfileId'")) {
        $shell = New-Object -ComObject WScript.Shell
        $shortcut = $shell.CreateShortcut($shortcutPath)
        $shortcut.TargetPath = $launcher
        $shortcut.Arguments = 'launch {0}' -f (ConvertTo-CpmQuotedArgument (ConvertTo-CpmProfileId -Value $ProfileId))
        $shortcut.WorkingDirectory = Split-Path -Parent $launcher
        $shortcut.Description = "CodexProfileManager profile=$(ConvertTo-CpmProfileId -Value $ProfileId)"
        if ($profile[0].applicationVersion) {
            $runtime = @(Get-CpmRuntime -Version ([string]$profile[0].applicationVersion) -Root $Root | Select-Object -First 1)
            if ($runtime -and $runtime.Ready) { $shortcut.IconLocation = $runtime.DesktopExe }
        }
        $shortcut.Save()
        Update-CpmProfileRecord -ProfileId $ProfileId -Changes @{ shortcutPath=$shortcutPath } -Root $Root
    }
    return $shortcutPath
}

function Remove-CpmShortcut {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$ProfileId, [string]$Root)

    $id = ConvertTo-CpmProfileId -Value $ProfileId
    $description = "CodexProfileManager profile=$id"
    $removed = @()
    $desktop = [Environment]::GetFolderPath('Desktop')
    foreach ($file in @(Get-ChildItem -LiteralPath $desktop -Filter '*.lnk' -ErrorAction SilentlyContinue)) {
        try {
            $shell = New-Object -ComObject WScript.Shell
            $shortcut = $shell.CreateShortcut($file.FullName)
            if ($shortcut.Description -eq $description) {
                if ($PSCmdlet.ShouldProcess($file.FullName, "Remove shortcut owned by profile '$id'")) {
                    Remove-Item -LiteralPath $file.FullName -Force
                    $removed += $file.FullName
                }
            }
        } catch { }
    }
    return $removed
}
