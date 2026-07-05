$ErrorActionPreference = 'Stop'

function Get-TransportRelativePath {
    param(
        [string]$RelativePath,
        [string]$TransportExtension,
        [string]$SuffixMode
    )

    if (-not $TransportExtension.StartsWith('.')) {
        $TransportExtension = ".$TransportExtension"
    }

    $directoryName = Split-Path $RelativePath -Parent
    $leaf = Split-Path $RelativePath -Leaf
    $extension = [System.IO.Path]::GetExtension($leaf)
    $stem = if ([string]::IsNullOrEmpty($extension)) {
        $leaf
    }
    else {
        $leaf.Substring(0, $leaf.Length - $extension.Length)
    }

    switch ($SuffixMode) {
        'Append' {
            $transportLeaf = "$leaf$TransportExtension"
        }
        'Replace' {
            if ([string]::IsNullOrEmpty($stem)) {
                $stem = ($leaf -replace '[^A-Za-z0-9_-]', '_')
            }

            $transportLeaf = "$stem$TransportExtension"
        }
        'Encode' {
            if ([string]::IsNullOrEmpty($extension)) {
                $transportLeaf = "$leaf.__noext$TransportExtension"
            }
            else {
                $safeExtension = ($extension.TrimStart('.') -replace '[^A-Za-z0-9_-]', '_')

                if ([string]::IsNullOrEmpty($stem)) {
                    $stem = '__dotfile'
                }

                $transportLeaf = "$stem.__ext_$safeExtension$TransportExtension"
            }
        }
    }

    if ([string]::IsNullOrEmpty($directoryName) -or $directoryName -eq '.') {
        return $transportLeaf
    }

    return (Join-Path $directoryName $transportLeaf) -replace '\\', '/'
}

function Test-TransportCollision {
    param([object[]]$ManifestFiles)

    $collisions = Get-TransportPathCollisions -ManifestFiles $ManifestFiles

    if ($collisions.Count -gt 0) {
        $lines = foreach ($collision in $collisions) {
            $sources = ($collision.originalPaths -join ', ')
            "$($collision.transportPath) <= $sources"
        }

        throw "Transport suffix mode created path collisions:`n$($lines -join "`n")"
    }
}

function New-ManifestRecordsFromSourcePlan {
    param(
        [object]$Plan,
        [string]$TransportExtension,
        [string]$SuffixMode
    )

    $manifestFiles = New-Object System.Collections.Generic.List[object]
    $exportItems = New-Object System.Collections.Generic.List[object]

    foreach ($record in $Plan.Files) {
        $transportPath = Get-TransportRelativePath -RelativePath $record.OriginalPath -TransportExtension $TransportExtension -SuffixMode $SuffixMode
        $manifestRecord = [pscustomobject]@{
            originalPath = $record.OriginalPath
            transportPath = $transportPath
            sha256 = $record.Sha256
            size = $record.Size
            sourceKind = $record.SourceKind
            objectId = $record.ObjectId
            lockedAfterWrite = $false
        }

        $manifestFiles.Add($manifestRecord)
        $exportItems.Add([pscustomobject]@{
            SourceRecord = $record
            ManifestRecord = $manifestRecord
        })
    }

    return [pscustomobject]@{
        ManifestFiles = $manifestFiles
        ExportItems = $exportItems
    }
}

function Resolve-TransportOptions {
    param(
        [object]$Plan,
        [string]$TransportExtension,
        [string]$SuffixMode
    )

    if ($Plan.Config.TransportExtension -and $TransportExtension -eq '.rescue') {
        $TransportExtension = $Plan.Config.TransportExtension
    }

    if ($Plan.Config.SuffixMode -and $SuffixMode -eq 'Encode') {
        $SuffixMode = $Plan.Config.SuffixMode
    }

    if (@('Append', 'Replace', 'Encode') -notcontains $SuffixMode) {
        throw "Unsupported suffixMode: $SuffixMode"
    }

    return [pscustomobject]@{
        TransportExtension = $TransportExtension
        SuffixMode = $SuffixMode
    }
}

function Invoke-ProjectDryRun {
    param(
        [string]$SourceRoot,
        [string]$SourceType,
        [string]$Ref = 'HEAD',
        [string]$DestinationRoot,
        [string]$TransportExtension,
        [string]$SuffixMode
    )

    $plan = Get-RescueSourcePlan -SourceRoot $SourceRoot -SourceType $SourceType -Ref $Ref
    $options = Resolve-TransportOptions -Plan $plan -TransportExtension $TransportExtension -SuffixMode $SuffixMode
    $records = New-ManifestRecordsFromSourcePlan -Plan $plan -TransportExtension $options.TransportExtension -SuffixMode $options.SuffixMode
    $collisions = Get-TransportPathCollisions -ManifestFiles $records.ManifestFiles
    $unrecoverableFiles = ConvertTo-UnrecoverableFileReport -SkippedFiles $plan.SkippedFiles
    $failedCount = $collisions.Count
    $conclusionSummary = New-RescueConclusionSummary `
        -RecoverableFiles $records.ManifestFiles.Count `
        -UnrecoverableFiles (@($unrecoverableFiles).Count) `
        -FailedFiles $failedCount

    $report = [pscustomobject]@{
        Source = $plan.Source
        SourceType = $plan.SourceType
        PlannedDestination = if ([string]::IsNullOrWhiteSpace($DestinationRoot)) { $null } else { [System.IO.Path]::GetFullPath($DestinationRoot) }
        Ref = $plan.Ref
        DetectedProjectTypes = $plan.DetectedProjectTypes
        SuffixMode = $options.SuffixMode
        TransportExtension = $options.TransportExtension
        CheckedAt = (Get-Date).ToString('o')
        RecoveryConclusion = $conclusionSummary.conclusion
        ConclusionSummary = $conclusionSummary
        PlannedFiles = ConvertTo-RecoverableFileReport -Files $records.ManifestFiles
        SkippedFiles = $plan.SkippedFiles
        UnrecoverableFiles = $unrecoverableFiles
        Collisions = $collisions
    }

    $reportPath = Join-Path $plan.Source 'project-rescue-dry-run-report.json'
    Write-JsonFile -Path $reportPath -Value $report

    Write-Host "Dry-run summary"
    Write-Host "  Source       : $($plan.Source)"
    Write-Host "  Source type  : $($plan.SourceType)"
    Write-Host "  Planned files: $($records.ManifestFiles.Count)"
    Write-Host "  Skipped files: $($plan.SkippedFiles.Count)"
    Write-Host "  Unrecoverable: $(@($unrecoverableFiles).Count)"
    Write-Host "  Collisions   : $($collisions.Count)"
    Write-Host "  Conclusion   : $($conclusionSummary.conclusion)"
    Write-Host "  Report       : $reportPath"

    if ($collisions.Count -gt 0) {
        throw 'Dry-run found transport path collisions. See project-rescue-dry-run-report.json for details.'
    }

    return $report
}

function Test-ProjectTransport {
    param(
        [string]$SourceRoot,
        [string]$ManifestPath
    )

    $source = [System.IO.Path]::GetFullPath($SourceRoot)

    if ([string]::IsNullOrWhiteSpace($ManifestPath)) {
        $ManifestPath = Join-Path $source 'project-rescue-manifest.json'
    }

    if (-not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
        throw "Manifest not found: $ManifestPath"
    }

    $manifest = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json

    if ($manifest.format -ne 'project-rescue-transport/v2' -and $manifest.format -ne 'project-rescue-suffix-transport/v1') {
        throw "Unsupported manifest format: $($manifest.format)"
    }

    $valid = New-Object System.Collections.Generic.List[object]
    $missing = New-Object System.Collections.Generic.List[object]
    $mismatched = New-Object System.Collections.Generic.List[object]
    $locked = New-Object System.Collections.Generic.List[object]

    foreach ($record in $manifest.files) {
        $sourcePath = Resolve-SafeChildPath -Root $source -RelativePath $record.transportPath

        if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
            $missing.Add([pscustomobject]@{
                path = $record.originalPath
                transportPath = $record.transportPath
                size = $record.size
                sha256 = $record.sha256
                status = 'missing'
            })
            continue
        }

        $actualHash = Get-FileSha256 -Path $sourcePath

        if (Test-EsafeNetLock -Path $sourcePath) {
            $locked.Add([pscustomobject]@{
                path = $record.originalPath
                transportPath = $record.transportPath
                size = (Get-Item -LiteralPath $sourcePath -Force).Length
                sha256 = $actualHash
                status = 'locked'
            })
            continue
        }

        if ($record.sha256 -and $actualHash -ne $record.sha256) {
            $mismatched.Add([pscustomobject]@{
                path = $record.originalPath
                transportPath = $record.transportPath
                expectedSha256 = $record.sha256
                actualSha256 = $actualHash
                status = 'mismatched'
            })
            continue
        }

        $valid.Add([pscustomobject]@{
            path = $record.originalPath
            transportPath = $record.transportPath
            size = (Get-Item -LiteralPath $sourcePath -Force).Length
            sha256 = $actualHash
            status = 'recoverable'
            sourceKind = $record.sourceKind
        })
    }

    $unrecoverableFiles = ConvertTo-UnrecoverableFileReport -SkippedFiles $manifest.skippedFiles
    $failedCount = $missing.Count + $mismatched.Count + $locked.Count
    $conclusionSummary = New-RescueConclusionSummary `
        -RecoverableFiles $valid.Count `
        -UnrecoverableFiles (@($unrecoverableFiles).Count) `
        -FailedFiles $failedCount

    $report = [pscustomobject]@{
        Source = $source
        Manifest = [System.IO.Path]::GetFullPath($ManifestPath)
        ManifestFormat = $manifest.format
        CheckedAt = (Get-Date).ToString('o')
        RecoveryConclusion = $conclusionSummary.conclusion
        ConclusionSummary = $conclusionSummary
        TotalFiles = $manifest.files.Count
        ValidFiles = $valid
        MissingFiles = $missing
        MismatchedFiles = $mismatched
        LockedFiles = $locked
        WarningSkippedFiles = $manifest.skippedFiles
        UnrecoverableFiles = $unrecoverableFiles
    }

    $reportPath = Join-Path $source 'project-rescue-validate-report.json'
    Write-JsonFile -Path $reportPath -Value $report

    Write-Host "Validate summary"
    Write-Host "  Source     : $source"
    Write-Host "  Manifest   : $([System.IO.Path]::GetFullPath($ManifestPath))"
    Write-Host "  Total files: $($manifest.files.Count)"
    Write-Host "  Valid      : $($valid.Count)"
    Write-Host "  Missing    : $($missing.Count)"
    Write-Host "  Mismatches : $($mismatched.Count)"
    Write-Host "  Locked     : $($locked.Count)"
    Write-Host "  Conclusion : $($conclusionSummary.conclusion)"
    Write-Host "  Report     : $reportPath"

    if ($failedCount -gt 0) {
        throw 'Transport validation failed. See project-rescue-validate-report.json for details.'
    }

    return $report
}

function Export-ProjectSuffixTransport {
    param(
        [string]$RepositoryRoot,
        [string]$Ref,
        [string]$DestinationRoot,
        [string]$TransportExtension,
        [string]$SuffixMode,
        [switch]$Force
    )

    $repository = Resolve-RepositoryRoot -RepositoryRoot $RepositoryRoot
    $destination = Initialize-CleanDirectory -Path $DestinationRoot -Force:$Force
    $records = Get-GitBlobRecords -Repository $repository -TreeRef $Ref
    $manifestFiles = New-Object System.Collections.Generic.List[object]

    foreach ($record in $records) {
        $transportPath = Get-TransportRelativePath -RelativePath $record.Path -TransportExtension $TransportExtension -SuffixMode $SuffixMode
        $manifestFiles.Add([pscustomobject]@{
            originalPath = $record.Path
            transportPath = $transportPath
            objectId = $record.ObjectId
            size = $record.Size
        })
    }

    Test-TransportCollision -ManifestFiles $manifestFiles

    Write-Host "Exporting suffix transport files..."

    $locked = New-Object System.Collections.Generic.List[object]
    $mismatched = New-Object System.Collections.Generic.List[object]
    $okCount = 0

    foreach ($fileRecord in $manifestFiles) {
        $targetPath = Resolve-SafeChildPath -Root $destination -RelativePath $fileRecord.transportPath
        New-Item -ItemType Directory -Path (Split-Path $targetPath -Parent) -Force | Out-Null

        $bytes = Get-GitBlobBytes -Repository $repository -ObjectId $fileRecord.objectId
        $expectedHash = Get-Sha256FromBytes -Bytes $bytes
        [System.IO.File]::WriteAllBytes($targetPath, $bytes)

        $actualHash = Get-FileSha256 -Path $targetPath
        $fileRecord | Add-Member -NotePropertyName sha256 -NotePropertyValue $expectedHash
        $fileRecord | Add-Member -NotePropertyName lockedAfterWrite -NotePropertyValue (Test-EsafeNetLock -Path $targetPath)

        if ($fileRecord.lockedAfterWrite) {
            $locked.Add($fileRecord)
        }
        elseif ($expectedHash -ne $actualHash) {
            $mismatched.Add([pscustomobject]@{
                originalPath = $fileRecord.originalPath
                transportPath = $fileRecord.transportPath
                expectedSha256 = $expectedHash
                actualSha256 = $actualHash
            })
        }
        else {
            $okCount += 1
        }
    }

    $manifestObject = [pscustomobject]@{
        format = 'project-rescue-suffix-transport/v1'
        repository = $repository
        ref = $Ref
        destination = $destination
        suffixMode = $SuffixMode
        transportExtension = $TransportExtension
        createdAt = (Get-Date).ToString('o')
        files = $manifestFiles
    }

    $manifestPath = Join-Path $destination 'project-rescue-manifest.json'
    Write-JsonFile -Path $manifestPath -Value $manifestObject

    $report = [pscustomobject]@{
        Destination = $destination
        Manifest = $manifestPath
        TotalFiles = $manifestFiles.Count
        CleanFiles = $okCount
        LockedFiles = $locked
        MismatchedFiles = $mismatched
        CheckedAt = (Get-Date).ToString('o')
    }

    $reportPath = Join-Path $destination 'project-rescue-export-report.json'
    Write-JsonFile -Path $reportPath -Value $report

    Write-Host ""
    Write-Host "Suffix export summary"
    Write-Host "  Destination : $destination"
    Write-Host "  Manifest    : $manifestPath"
    Write-Host "  Total files : $($manifestFiles.Count)"
    Write-Host "  Clean files : $okCount"
    Write-Host "  Locked files: $($locked.Count)"
    Write-Host "  Mismatches  : $($mismatched.Count)"
    Write-Host "  Report      : $reportPath"

    if ($locked.Count -gt 0) {
        Write-Host ""
        Write-Host "Locked after write:"
        $locked | ForEach-Object { Write-Host "  $($_.originalPath) -> $($_.transportPath)" }
    }

    if (($locked.Count + $mismatched.Count) -gt 0) {
        throw 'Suffix export verification failed. See project-rescue-export-report.json for details.'
    }

    return $report
}

function Restore-ProjectSuffixTransport {
    param(
        [string]$SourceRoot,
        [string]$DestinationRoot,
        [string]$ManifestPath,
        [switch]$Force
    )

    $source = [System.IO.Path]::GetFullPath($SourceRoot)

    if ([string]::IsNullOrWhiteSpace($ManifestPath)) {
        $ManifestPath = Join-Path $source 'project-rescue-manifest.json'
    }

    if (-not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
        throw "Manifest not found: $ManifestPath"
    }

    $manifest = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json

    if ($manifest.format -eq 'project-rescue-transport/v2') {
        return Restore-ProjectTransport -SourceRoot $SourceRoot -DestinationRoot $DestinationRoot -ManifestPath $ManifestPath -Force:$Force
    }

    $destination = Initialize-CleanDirectory -Path $DestinationRoot -Force:$Force

    $locked = New-Object System.Collections.Generic.List[object]
    $mismatched = New-Object System.Collections.Generic.List[object]
    $missing = New-Object System.Collections.Generic.List[object]
    $okCount = 0

    Write-Host "Restoring suffix transport files..."

    foreach ($record in $manifest.files) {
        $sourcePath = Resolve-SafeChildPath -Root $source -RelativePath $record.transportPath
        $targetPath = Resolve-SafeChildPath -Root $destination -RelativePath $record.originalPath

        if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
            $missing.Add($record)
            continue
        }

        New-Item -ItemType Directory -Path (Split-Path $targetPath -Parent) -Force | Out-Null
        [System.IO.File]::WriteAllBytes($targetPath, (Get-FileBytes -Path $sourcePath))

        $actualHash = Get-FileSha256 -Path $targetPath

        if (Test-EsafeNetLock -Path $targetPath) {
            $locked.Add($record)
        }
        elseif ($record.sha256 -and $actualHash -ne $record.sha256) {
            $mismatched.Add([pscustomobject]@{
                originalPath = $record.originalPath
                expectedSha256 = $record.sha256
                actualSha256 = $actualHash
            })
        }
        else {
            $okCount += 1
        }
    }

    $report = [pscustomobject]@{
        Source = $source
        Destination = $destination
        Manifest = [System.IO.Path]::GetFullPath($ManifestPath)
        TotalFiles = $manifest.files.Count
        CleanFiles = $okCount
        LockedFiles = $locked
        MismatchedFiles = $mismatched
        MissingFiles = $missing
        CheckedAt = (Get-Date).ToString('o')
    }

    $reportPath = Join-Path $destination 'project-rescue-restore-report.json'
    Write-JsonFile -Path $reportPath -Value $report

    Write-Host ""
    Write-Host "Suffix restore summary"
    Write-Host "  Destination : $destination"
    Write-Host "  Total files : $($manifest.files.Count)"
    Write-Host "  Clean files : $okCount"
    Write-Host "  Locked files: $($locked.Count)"
    Write-Host "  Mismatches  : $($mismatched.Count)"
    Write-Host "  Missing     : $($missing.Count)"
    Write-Host "  Report      : $reportPath"

    if ($locked.Count -gt 0) {
        Write-Host ""
        Write-Host "Locked after restore:"
        $locked | ForEach-Object { Write-Host "  $($_.originalPath)" }
    }

    if (($locked.Count + $mismatched.Count + $missing.Count) -gt 0) {
        throw 'Suffix restore verification failed. See project-rescue-restore-report.json for details.'
    }

    return $report
}

function Export-ProjectTransport {
    param(
        [string]$SourceRoot,
        [string]$SourceType,
        [string]$Ref = 'HEAD',
        [string]$DestinationRoot,
        [string]$TransportExtension,
        [string]$SuffixMode,
        [switch]$Force
    )

    if ([string]::IsNullOrWhiteSpace($DestinationRoot)) {
        throw 'export requires -Destination'
    }

    $plan = Get-RescueSourcePlan -SourceRoot $SourceRoot -SourceType $SourceType -Ref $Ref

    $options = Resolve-TransportOptions -Plan $plan -TransportExtension $TransportExtension -SuffixMode $SuffixMode
    $TransportExtension = $options.TransportExtension
    $SuffixMode = $options.SuffixMode

    $destination = Initialize-CleanDirectory -Path $DestinationRoot -Force:$Force
    $records = New-ManifestRecordsFromSourcePlan -Plan $plan -TransportExtension $TransportExtension -SuffixMode $SuffixMode
    $manifestFiles = $records.ManifestFiles
    $exportItems = $records.ExportItems

    Test-TransportCollision -ManifestFiles $manifestFiles

    Write-Host "Exporting project transport files..."

    $lockedAfterWrite = New-Object System.Collections.Generic.List[object]
    $mismatched = New-Object System.Collections.Generic.List[object]
    $okCount = 0

    foreach ($item in $exportItems) {
        $record = $item.SourceRecord
        $fileRecord = $item.ManifestRecord
        $targetPath = Resolve-SafeChildPath -Root $destination -RelativePath $fileRecord.transportPath
        New-Item -ItemType Directory -Path (Split-Path $targetPath -Parent) -Force | Out-Null

        $bytes = Get-RescueRecordBytes -Record $record
        $expectedHash = Get-Sha256FromBytes -Bytes $bytes
        $fileRecord.sha256 = $expectedHash
        $fileRecord.size = $bytes.Length

        [System.IO.File]::WriteAllBytes($targetPath, $bytes)

        $actualHash = Get-FileSha256 -Path $targetPath
        $fileRecord.lockedAfterWrite = (Test-EsafeNetLock -Path $targetPath)

        if ($fileRecord.lockedAfterWrite) {
            $lockedAfterWrite.Add($fileRecord)
        }
        elseif ($expectedHash -ne $actualHash) {
            $mismatched.Add([pscustomobject]@{
                originalPath = $fileRecord.originalPath
                transportPath = $fileRecord.transportPath
                expectedSha256 = $expectedHash
                actualSha256 = $actualHash
            })
        }
        else {
            $okCount += 1
        }
    }

    $manifestObject = [pscustomobject]@{
        format = 'project-rescue-transport/v2'
        source = $plan.Source
        sourceType = $plan.SourceType
        repository = $plan.Repository
        ref = $plan.Ref
        destination = $destination
        detectedProjectTypes = $plan.DetectedProjectTypes
        suffixMode = $SuffixMode
        transportExtension = $TransportExtension
        createdAt = (Get-Date).ToString('o')
        files = $manifestFiles
        skippedFiles = $plan.SkippedFiles
    }

    $manifestPath = Join-Path $destination 'project-rescue-manifest.json'
    Write-JsonFile -Path $manifestPath -Value $manifestObject

    $lockedSourceFiles = @($plan.SkippedFiles | Where-Object { $_.reason -eq 'locked' })
    $unrecoverableFiles = ConvertTo-UnrecoverableFileReport -SkippedFiles $plan.SkippedFiles
    $conclusionSummary = New-RescueConclusionSummary `
        -RecoverableFiles $okCount `
        -UnrecoverableFiles (@($unrecoverableFiles).Count) `
        -FailedFiles ($lockedAfterWrite.Count + $mismatched.Count)
    $report = [pscustomobject]@{
        Source = $plan.Source
        SourceType = $plan.SourceType
        Destination = $destination
        Manifest = $manifestPath
        RecoveryConclusion = $conclusionSummary.conclusion
        ConclusionSummary = $conclusionSummary
        TotalFiles = $manifestFiles.Count
        CleanFiles = $okCount
        RecoverableFiles = ConvertTo-RecoverableFileReport -Files $manifestFiles
        SkippedFiles = $plan.SkippedFiles
        LockedSourceFiles = $lockedSourceFiles
        UnrecoverableFiles = $unrecoverableFiles
        LockedAfterWriteFiles = $lockedAfterWrite
        MismatchedFiles = $mismatched
        CheckedAt = (Get-Date).ToString('o')
    }

    $reportPath = Join-Path $destination 'project-rescue-export-report.json'
    Write-JsonFile -Path $reportPath -Value $report

    Write-Host ""
    Write-Host "Export summary"
    Write-Host "  Destination      : $destination"
    Write-Host "  Manifest         : $manifestPath"
    Write-Host "  Source type      : $($plan.SourceType)"
    Write-Host "  Total files      : $($manifestFiles.Count)"
    Write-Host "  Clean files      : $okCount"
    Write-Host "  Skipped files    : $($plan.SkippedFiles.Count)"
    Write-Host "  Locked source    : $($lockedSourceFiles.Count)"
    Write-Host "  Locked after write: $($lockedAfterWrite.Count)"
    Write-Host "  Mismatches       : $($mismatched.Count)"
    Write-Host "  Conclusion       : $($conclusionSummary.conclusion)"
    Write-Host "  Report           : $reportPath"

    if ($lockedSourceFiles.Count -gt 0) {
        Write-Host ""
        Write-Host "Skipped locked source files:"
        $lockedSourceFiles | ForEach-Object { Write-Host "  $($_.path) [$($_.recovery)]" }
    }

    if (($lockedAfterWrite.Count + $mismatched.Count) -gt 0) {
        throw 'Export verification failed. See project-rescue-export-report.json for details.'
    }

    return $report
}

function Restore-ProjectTransport {
    param(
        [string]$SourceRoot,
        [string]$DestinationRoot,
        [string]$ManifestPath,
        [switch]$Force
    )

    $source = [System.IO.Path]::GetFullPath($SourceRoot)

    if ([string]::IsNullOrWhiteSpace($ManifestPath)) {
        $ManifestPath = Join-Path $source 'project-rescue-manifest.json'
    }

    if (-not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
        throw "Manifest not found: $ManifestPath"
    }

    $manifest = Get-Content -LiteralPath $ManifestPath -Raw -Encoding UTF8 | ConvertFrom-Json

    if ($manifest.format -ne 'project-rescue-transport/v2' -and $manifest.format -ne 'project-rescue-suffix-transport/v1') {
        throw "Unsupported manifest format: $($manifest.format)"
    }

    $destination = Initialize-CleanDirectory -Path $DestinationRoot -Force:$Force
    $locked = New-Object System.Collections.Generic.List[object]
    $mismatched = New-Object System.Collections.Generic.List[object]
    $missing = New-Object System.Collections.Generic.List[object]
    $okCount = 0

    Write-Host "Restoring project transport files..."

    foreach ($record in $manifest.files) {
        $sourcePath = Resolve-SafeChildPath -Root $source -RelativePath $record.transportPath
        $targetPath = Resolve-SafeChildPath -Root $destination -RelativePath $record.originalPath

        if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
            $missing.Add($record)
            continue
        }

        New-Item -ItemType Directory -Path (Split-Path $targetPath -Parent) -Force | Out-Null
        [System.IO.File]::WriteAllBytes($targetPath, (Get-FileBytes -Path $sourcePath))

        $actualHash = Get-FileSha256 -Path $targetPath

        if (Test-EsafeNetLock -Path $targetPath) {
            $locked.Add($record)
        }
        elseif ($record.sha256 -and $actualHash -ne $record.sha256) {
            $mismatched.Add([pscustomobject]@{
                originalPath = $record.originalPath
                expectedSha256 = $record.sha256
                actualSha256 = $actualHash
            })
        }
        else {
            $okCount += 1
        }
    }

    $failedCount = $mismatched.Count + $missing.Count
    $conclusionSummary = New-RescueConclusionSummary `
        -RecoverableFiles $okCount `
        -NeedsCleanMachineRestoreFiles $locked.Count `
        -FailedFiles $failedCount

    $report = [pscustomobject]@{
        Source = $source
        Destination = $destination
        Manifest = [System.IO.Path]::GetFullPath($ManifestPath)
        ManifestFormat = $manifest.format
        RecoveryConclusion = $conclusionSummary.conclusion
        ConclusionSummary = $conclusionSummary
        TotalFiles = $manifest.files.Count
        CleanFiles = $okCount
        LockedFiles = $locked
        NeedsCleanMachineRestoreFiles = ConvertTo-NeedsCleanMachineFileReport -Files $locked
        MismatchedFiles = $mismatched
        MissingFiles = $missing
        SkippedSourceFiles = $manifest.skippedFiles
        CheckedAt = (Get-Date).ToString('o')
    }

    $reportPath = Join-Path $destination 'project-rescue-restore-report.json'
    Write-JsonFile -Path $reportPath -Value $report

    Write-Host ""
    Write-Host "Restore summary"
    Write-Host "  Destination : $destination"
    Write-Host "  Total files : $($manifest.files.Count)"
    Write-Host "  Clean files : $okCount"
    Write-Host "  Locked files: $($locked.Count)"
    Write-Host "  Mismatches  : $($mismatched.Count)"
    Write-Host "  Missing     : $($missing.Count)"
    Write-Host "  Conclusion  : $($conclusionSummary.conclusion)"
    Write-Host "  Report      : $reportPath"

    if (($locked.Count + $mismatched.Count + $missing.Count) -gt 0) {
        throw 'Restore verification failed. See project-rescue-restore-report.json for details.'
    }

    return $report
}
