function Remove-CpmProfile {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory)][string]$ProfileId,
        [string]$Root,
        [switch]$KeepData,
        [switch]$Force
    )

    if (-not $Force) { throw 'Pass -Force after confirming the exact profile removal target.' }
    $paths = Get-CpmProfilePaths -ProfileId $ProfileId -Root $Root
    if (@(Get-CpmProfile -ProfileId $paths.Id -Root $paths.Manager.Root).Count -eq 0) { throw "Managed profile not found: $($paths.Id)" }

    $processes = @(Get-CpmProfileProcess -ProfileId $paths.Id -Root $paths.Manager.Root)
    if ($processes.Count) {
        Stop-CpmProfile -ProfileId $paths.Id -Root $paths.Manager.Root -Force -Confirm:$false -WhatIf:$WhatIfPreference | Out-Null
    }
    Remove-CpmShortcut -ProfileId $paths.Id -Root $paths.Manager.Root -WhatIf:$WhatIfPreference | Out-Null
    if (-not $PSCmdlet.ShouldProcess($paths.Root, $(if ($KeepData) { 'Unregister profile and retain its state backup' } else { 'Permanently delete profile state including authentication' }))) {
        return [pscustomobject]@{ ProfileId=$paths.Id; Removed=$false; WhatIf=$true; ProfileRoot=$paths.Root }
    }

    Invoke-CpmWithMutex -Root $paths.Manager.Root -Scope 'registry' -ScriptBlock {
        $registry = Get-CpmRegistry -Root $paths.Manager.Root
        if (-not @($registry.profiles | Where-Object { [string]$_.id -eq $paths.Id }).Count) {
            throw "Managed profile not found: $($paths.Id)"
        }
        $movedTo = $null
        if (Test-Path -LiteralPath $paths.Root) {
            $source = Assert-CpmDescendantPath -Path $paths.Root -Root $paths.Manager.ProfilesRoot
            Assert-CpmNoReparsePoints -Path $source
            $destinationRoot = if ($KeepData) { $paths.Manager.BackupsRoot } else { $paths.Manager.TrashRoot }
            New-Item -ItemType Directory -Path $destinationRoot -Force | Out-Null
            $suffix = if ($KeepData) { [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss') } else { [guid]::NewGuid().ToString('n') }
            $movedTo = Join-Path $destinationRoot ("{0}-{1}" -f $paths.Id, $suffix)
            [IO.Directory]::Move($source, $movedTo)
        }
        try {
            $registry.profiles = @($registry.profiles | Where-Object { [string]$_.id -ne $paths.Id })
            Save-CpmRegistry -Registry $registry -Paths $paths.Manager
        } catch {
            if ($movedTo -and (Test-Path -LiteralPath $movedTo) -and -not (Test-Path -LiteralPath $paths.Root)) {
                [IO.Directory]::Move($movedTo, $paths.Root)
            }
            throw
        }
        if ($movedTo -and -not $KeepData -and (Test-Path -LiteralPath $movedTo)) {
            $trashTarget = Assert-CpmDescendantPath -Path $movedTo -Root $paths.Manager.TrashRoot
            Assert-CpmNoReparsePoints -Path $trashTarget
            Remove-Item -LiteralPath $trashTarget -Recurse -Force
        }
        return [pscustomobject]@{
            ProfileId = $paths.Id
            Removed = $true
            DataRetained = [bool]$KeepData
            BackupPath = if ($KeepData) { $movedTo } else { '' }
        }
    }
}
