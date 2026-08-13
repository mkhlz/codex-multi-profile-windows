function New-CpmEmptyRegistry {
    [pscustomobject]@{
        schemaVersion = $script:CpmSchemaVersion
        profiles = @()
    }
}
function Get-CpmRegistry {
    [CmdletBinding()]
    param([string]$Root)

    $paths = Get-CpmPaths -Root $Root
    if (-not (Test-Path -LiteralPath $paths.Registry -PathType Leaf)) {
        return New-CpmEmptyRegistry
    }

    try {
        $registry = Get-Content -Raw -LiteralPath $paths.Registry | ConvertFrom-Json
    } catch {
        throw "The profile registry is not valid JSON: $($paths.Registry)"
    }

    if ($null -eq $registry.schemaVersion -or
        [int]$registry.schemaVersion -ne $script:CpmSchemaVersion) {
        throw "Unsupported profile registry schema: $($registry.schemaVersion)"
    }

    if ($null -eq $registry.profiles) {
        $registry | Add-Member -NotePropertyName profiles -NotePropertyValue @() -Force
    } else {
        $registry.profiles = @($registry.profiles)
    }

    return $registry
}

function Save-CpmRegistry {
    param(
        [Parameter(Mandatory)]$Registry,
        [Parameter(Mandatory)]$Paths
    )

    $Registry.schemaVersion = $script:CpmSchemaVersion
    $Registry.profiles = @($Registry.profiles | Sort-Object id)
    $json = $Registry | ConvertTo-Json -Depth 8
    Write-CpmAtomicText -Path $Paths.Registry -Text ($json + [Environment]::NewLine)
}
