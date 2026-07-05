$ErrorActionPreference = 'Stop'

function Get-RescueConclusion {
    param(
        [int]$RecoverableFiles = 0,
        [int]$NeedsCleanMachineRestoreFiles = 0,
        [int]$UnrecoverableFiles = 0,
        [int]$FailedFiles = 0
    )

    if (($UnrecoverableFiles + $FailedFiles) -gt 0) {
        return 'unrecoverable-without-clean-copy'
    }

    if ($NeedsCleanMachineRestoreFiles -gt 0) {
        return 'needs-clean-machine-restore'
    }

    return 'recoverable'
}

function Get-RescueUnrecoverableFiles {
    param([object[]]$SkippedFiles)

    return @($SkippedFiles | Where-Object {
        $_.reason -eq 'locked' -and $_.recovery -eq 'unrecoverable-without-clean-copy'
    })
}

function New-RescueConclusionSummary {
    param(
        [int]$RecoverableFiles = 0,
        [int]$NeedsCleanMachineRestoreFiles = 0,
        [int]$UnrecoverableFiles = 0,
        [int]$FailedFiles = 0
    )

    return [pscustomobject]@{
        conclusion = Get-RescueConclusion `
            -RecoverableFiles $RecoverableFiles `
            -NeedsCleanMachineRestoreFiles $NeedsCleanMachineRestoreFiles `
            -UnrecoverableFiles $UnrecoverableFiles `
            -FailedFiles $FailedFiles
        recoverableFiles = $RecoverableFiles
        needsCleanMachineRestoreFiles = $NeedsCleanMachineRestoreFiles
        unrecoverableFiles = $UnrecoverableFiles
        failedFiles = $FailedFiles
    }
}

function ConvertTo-RecoverableFileReport {
    param([object[]]$Files)

    return @($Files | ForEach-Object {
        [pscustomobject]@{
            path = $_.originalPath
            transportPath = $_.transportPath
            size = $_.size
            sha256 = $_.sha256
            status = 'recoverable'
            sourceKind = $_.sourceKind
        }
    })
}

function ConvertTo-UnrecoverableFileReport {
    param([object[]]$SkippedFiles)

    return @(Get-RescueUnrecoverableFiles -SkippedFiles $SkippedFiles | ForEach-Object {
        [pscustomobject]@{
            path = $_.path
            size = $_.size
            sha256 = $_.sha256
            status = 'unrecoverable-without-clean-copy'
            reason = $_.reason
            sourceKind = $_.sourceKind
        }
    })
}

function ConvertTo-NeedsCleanMachineFileReport {
    param([object[]]$Files)

    return @($Files | ForEach-Object {
        [pscustomobject]@{
            path = if ($_.originalPath) { $_.originalPath } else { $_.path }
            transportPath = $_.transportPath
            size = $_.size
            sha256 = $_.sha256
            status = 'needs-clean-machine-restore'
            reason = 'locked-after-restore'
            sourceKind = $_.sourceKind
        }
    })
}

function Get-TransportPathCollisions {
    param([object[]]$ManifestFiles)

    $groups = $ManifestFiles | Group-Object transportPath | Where-Object { $_.Count -gt 1 }

    return @($groups | ForEach-Object {
        [pscustomobject]@{
            transportPath = $_.Name
            originalPaths = @($_.Group.originalPath)
        }
    })
}
