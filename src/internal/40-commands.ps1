$ErrorActionPreference = 'Stop'

function Invoke-RescueScan {
    param([string]$Root)

    $scanRoot = [System.IO.Path]::GetFullPath($Root)

    if (-not (Test-Path -LiteralPath $scanRoot)) {
        throw "Scan root does not exist: $scanRoot"
    }

    $locked = New-Object System.Collections.Generic.List[object]
    $files = Get-ChildItem -LiteralPath $scanRoot -Recurse -File -Force

    foreach ($file in $files) {
        if (Test-EsafeNetLock -Path $file.FullName) {
            $locked.Add([pscustomobject]@{
                Path = $file.FullName.Substring($scanRoot.Length).TrimStart([char]92)
                Length = $file.Length
            })
        }
    }

    $report = [pscustomobject]@{
        Root = $scanRoot
        CheckedAt = (Get-Date).ToString('o')
        TotalFiles = $files.Count
        LockedFiles = $locked
    }

    $reportPath = Join-Path $scanRoot 'project-rescue-scan.json'
    Write-JsonFile -Path $reportPath -Value $report

    Write-Host "Scan summary"
    Write-Host "  Root        : $scanRoot"
    Write-Host "  Total files : $($files.Count)"
    Write-Host "  Locked files: $($locked.Count)"
    Write-Host "  Report      : $reportPath"

    if ($locked.Count -gt 0) {
        Write-Host ""
        Write-Host "Locked files:"
        $locked | ForEach-Object { Write-Host "  $($_.Path)" }
    }

    return $report
}

function Restore-ProjectFromGitObjects {
    param(
        [string]$RepositoryRoot,
        [string]$Ref,
        [string]$DestinationRoot,
        [switch]$Force
    )

    $repository = Resolve-RepositoryRoot -RepositoryRoot $RepositoryRoot
    $destination = Initialize-CleanDirectory -Path $DestinationRoot -Force:$Force
    $records = Get-GitBlobRecords -Repository $repository -TreeRef $Ref

    $exactCount = 0
    $lineEndingAdjusted = New-Object System.Collections.Generic.List[object]
    $locked = New-Object System.Collections.Generic.List[object]
    $mismatched = New-Object System.Collections.Generic.List[object]
    $missing = New-Object System.Collections.Generic.List[object]

    Write-Host "Restoring files from git object database..."

    foreach ($record in $records) {
        $targetPath = Resolve-SafeChildPath -Root $destination -RelativePath $record.Path
        New-Item -ItemType Directory -Path (Split-Path $targetPath -Parent) -Force | Out-Null

        $expectedBytes = Get-GitBlobBytes -Repository $repository -ObjectId $record.ObjectId
        [System.IO.File]::WriteAllBytes($targetPath, $expectedBytes)

        if (-not (Test-Path -LiteralPath $targetPath -PathType Leaf)) {
            $missing.Add($record)
            continue
        }

        $actualBytes = Get-FileBytes -Path $targetPath
        $expectedHash = Get-Sha256FromBytes -Bytes $expectedBytes
        $actualHash = Get-Sha256FromBytes -Bytes $actualBytes

        if (Test-EsafeNetLock -Path $targetPath) {
            $locked.Add([pscustomobject]@{
                Path = $record.Path
                ExpectedSha256 = $expectedHash
                ActualSha256 = $actualHash
            })
            continue
        }

        if ($expectedHash -eq $actualHash) {
            $exactCount += 1
            continue
        }

        $expectedNormalizedHash = Get-Sha256FromBytes -Bytes (ConvertTo-NormalizedLineEndingBytes -Bytes $expectedBytes)
        $actualNormalizedHash = Get-Sha256FromBytes -Bytes (ConvertTo-NormalizedLineEndingBytes -Bytes $actualBytes)

        if ($expectedNormalizedHash -eq $actualNormalizedHash) {
            $lineEndingAdjusted.Add([pscustomobject]@{
                Path = $record.Path
                ExpectedSha256 = $expectedHash
                ActualSha256 = $actualHash
            })
        }
        else {
            $mismatched.Add([pscustomobject]@{
                Path = $record.Path
                ExpectedSha256 = $expectedHash
                ActualSha256 = $actualHash
            })
        }
    }

    $cleanCount = $exactCount + $lineEndingAdjusted.Count
    $report = [pscustomobject]@{
        Repository = $repository
        Ref = $Ref
        Destination = $destination
        CheckedAt = (Get-Date).ToString('o')
        TotalFiles = $records.Count
        CleanFiles = $cleanCount
        ExactFiles = $exactCount
        LineEndingAdjustedFiles = $lineEndingAdjusted
        LockedFiles = $locked
        MismatchedFiles = $mismatched
        MissingFiles = $missing
    }

    $reportPath = Join-Path $destination 'project-rescue-report.json'
    Write-JsonFile -Path $reportPath -Value $report

    Write-Host ""
    Write-Host "Recover summary"
    Write-Host "  Destination : $destination"
    Write-Host "  Total files : $($records.Count)"
    Write-Host "  Clean files : $cleanCount"
    Write-Host "  Locked files: $($locked.Count)"
    Write-Host "  Mismatches  : $($mismatched.Count)"
    Write-Host "  Missing     : $($missing.Count)"
    Write-Host "  Report      : $reportPath"

    if ($locked.Count -gt 0) {
        Write-Host ""
        Write-Host "Locked files:"
        $locked | ForEach-Object { Write-Host "  $($_.Path)" }
    }

    if (($locked.Count + $mismatched.Count + $missing.Count) -gt 0) {
        throw 'Recover verification failed. See project-rescue-report.json for details.'
    }

    return $report
}

function New-ProjectGitBundle {
    param(
        [string]$RepositoryRoot,
        [string]$Ref,
        [string]$BundlePath,
        [switch]$Force
    )

    $repository = Resolve-RepositoryRoot -RepositoryRoot $RepositoryRoot
    $bundleFull = [System.IO.Path]::GetFullPath($BundlePath)
    $bundleParent = Split-Path $bundleFull -Parent

    if (-not (Test-Path -LiteralPath $bundleParent)) {
        New-Item -ItemType Directory -Path $bundleParent -Force | Out-Null
    }

    if ((Test-Path -LiteralPath $bundleFull) -and -not $Force) {
        throw "Bundle already exists: $bundleFull. Use -Force to replace it."
    }

    if (Test-Path -LiteralPath $bundleFull) {
        Remove-Item -LiteralPath $bundleFull -Force
    }

    $null = Invoke-GitText -Repository $repository -Arguments @('rev-parse', '--verify', "$Ref^{commit}")
    $commit = (Invoke-GitText -Repository $repository -Arguments @('rev-parse', $Ref)).Trim()
    $fileCount = ((Invoke-GitText -Repository $repository -Arguments @('ls-tree', '-r', '--name-only', $Ref)) -split "`r?`n" | Where-Object { $_ }).Count

    Write-Host "Creating git bundle..."
    Invoke-GitNoOutput -Repository $repository -Arguments @('bundle', 'create', $bundleFull, $Ref)

    Write-Host "Verifying git bundle..."
    $null = Invoke-GitText -Repository $repository -Arguments @('bundle', 'verify', $bundleFull)
    $locked = Test-EsafeNetLock -Path $bundleFull

    $report = [pscustomobject]@{
        Repository = $repository
        Ref = $Ref
        Commit = $commit
        Bundle = $bundleFull
        FileCount = $fileCount
        Size = (Get-Item -LiteralPath $bundleFull).Length
        Locked = $locked
        CheckedAt = (Get-Date).ToString('o')
    }

    $reportPath = "$bundleFull.report.json"
    Write-JsonFile -Path $reportPath -Value $report

    Write-Host ""
    Write-Host "Bundle summary"
    Write-Host "  Bundle    : $bundleFull"
    Write-Host "  Commit    : $commit"
    Write-Host "  File count: $fileCount"
    Write-Host "  Locked    : $locked"
    Write-Host "  Report    : $reportPath"

    if ($locked) {
        throw 'Bundle verification failed. The bundle appears to contain a lock marker.'
    }

    return $report
}

function Invoke-RescueInspect {
    param(
        [string]$SourceRoot,
        [string]$SourceType,
        [string]$Ref = 'HEAD'
    )

    $plan = Get-RescueSourcePlan -SourceRoot $SourceRoot -SourceType $SourceType -Ref $Ref
    $locked = @($plan.SkippedFiles | Where-Object { $_.reason -eq 'locked' })
    $excluded = @($plan.SkippedFiles | Where-Object { $_.reason -eq 'excluded' })
    $unreadable = @($plan.SkippedFiles | Where-Object { $_.reason -eq 'unreadable' })
    $unrecoverableFiles = ConvertTo-UnrecoverableFileReport -SkippedFiles $plan.SkippedFiles
    $conclusionSummary = New-RescueConclusionSummary `
        -RecoverableFiles $plan.Files.Count `
        -UnrecoverableFiles (@($unrecoverableFiles).Count) `
        -FailedFiles $unreadable.Count

    $recommendedCommand = if ($plan.SourceType -eq 'Git') {
        "export -Source `"$($plan.Source)`" -SourceType Git -Destination <transport-dir>"
    }
    else {
        "export -Source `"$($plan.Source)`" -SourceType Directory -Destination <transport-dir>"
    }

    $report = [pscustomobject]@{
        Source = $plan.Source
        SourceType = $plan.SourceType
        Repository = $plan.Repository
        Ref = $plan.Ref
        DetectedProjectTypes = $plan.DetectedProjectTypes
        ConfigPath = if ($plan.Config.Exists) { $plan.Config.Path } else { $null }
        CheckedAt = (Get-Date).ToString('o')
        RecoveryConclusion = $conclusionSummary.conclusion
        ConclusionSummary = $conclusionSummary
        RecoverableFiles = $plan.Files.Count
        SkippedFiles = $plan.SkippedFiles
        LockedFiles = $locked
        UnrecoverableFiles = $unrecoverableFiles
        ExcludedCount = $excluded.Count
        UnreadableCount = $unreadable.Count
        RecommendedCommand = $recommendedCommand
    }

    $reportPath = Join-Path $plan.Source 'project-rescue-inspect-report.json'
    Write-JsonFile -Path $reportPath -Value $report

    Write-Host "Inspect summary"
    Write-Host "  Source      : $($plan.Source)"
    Write-Host "  Source type : $($plan.SourceType)"
    Write-Host "  Project     : $($plan.DetectedProjectTypes -join ', ')"
    Write-Host "  Recoverable : $($plan.Files.Count)"
    Write-Host "  Locked      : $($locked.Count)"
    Write-Host "  Excluded    : $($excluded.Count)"
    Write-Host "  Unreadable  : $($unreadable.Count)"
    Write-Host "  Conclusion  : $($conclusionSummary.conclusion)"
    Write-Host "  Report      : $reportPath"

    if ($locked.Count -gt 0) {
        Write-Host ""
        Write-Host "Locked files:"
        $locked | ForEach-Object { Write-Host "  $($_.path) [$($_.recovery)]" }
    }

    return $report
}

function Invoke-ProjectRescueAll {
    param(
        [string]$SourceRoot,
        [string]$SourceType,
        [string]$Ref = 'HEAD',
        [string]$DestinationRoot,
        [string]$TransportExtension,
        [string]$SuffixMode,
        [switch]$Force
    )

    if ([string]::IsNullOrWhiteSpace($SourceRoot)) {
        throw 'rescue all requires -Source'
    }

    if ([string]::IsNullOrWhiteSpace($DestinationRoot)) {
        throw 'rescue all requires -Destination'
    }

    Write-Host "Rescue all: inspect"
    $inspectReport = Invoke-RescueInspect -SourceRoot $SourceRoot -SourceType $SourceType -Ref $Ref

    Write-Host ""
    Write-Host "Rescue all: export"
    $exportReport = Export-ProjectTransport `
        -SourceRoot $SourceRoot `
        -SourceType $SourceType `
        -Ref $Ref `
        -DestinationRoot $DestinationRoot `
        -TransportExtension $TransportExtension `
        -SuffixMode $SuffixMode `
        -Force:$Force

    Write-Host ""
    Write-Host "Rescue all: validate"
    $validateReport = Test-ProjectTransport -SourceRoot $DestinationRoot

    $unrecoverableCount = @($exportReport.UnrecoverableFiles).Count
    $conclusionSummary = New-RescueConclusionSummary `
        -RecoverableFiles $validateReport.ValidFiles.Count `
        -UnrecoverableFiles $unrecoverableCount `
        -FailedFiles ($validateReport.MissingFiles.Count + $validateReport.MismatchedFiles.Count + $validateReport.LockedFiles.Count)

    $report = [pscustomobject]@{
        Source = [System.IO.Path]::GetFullPath($SourceRoot)
        Destination = [System.IO.Path]::GetFullPath($DestinationRoot)
        Ref = $Ref
        CheckedAt = (Get-Date).ToString('o')
        RecoveryConclusion = $conclusionSummary.conclusion
        ConclusionSummary = $conclusionSummary
        Inspect = [pscustomobject]@{
            RecoverableFiles = $inspectReport.RecoverableFiles
            LockedFiles = $inspectReport.LockedFiles
            Report = Join-Path ([System.IO.Path]::GetFullPath($SourceRoot)) 'project-rescue-inspect-report.json'
        }
        Export = [pscustomobject]@{
            Manifest = $exportReport.Manifest
            TotalFiles = $exportReport.TotalFiles
            CleanFiles = $exportReport.CleanFiles
            SkippedFiles = $exportReport.SkippedFiles
            Report = Join-Path ([System.IO.Path]::GetFullPath($DestinationRoot)) 'project-rescue-export-report.json'
        }
        Validate = [pscustomobject]@{
            TotalFiles = $validateReport.TotalFiles
            ValidFiles = $validateReport.ValidFiles.Count
            MissingFiles = $validateReport.MissingFiles.Count
            MismatchedFiles = $validateReport.MismatchedFiles.Count
            LockedFiles = $validateReport.LockedFiles.Count
            Report = Join-Path ([System.IO.Path]::GetFullPath($DestinationRoot)) 'project-rescue-validate-report.json'
        }
    }

    $reportPath = Join-Path ([System.IO.Path]::GetFullPath($DestinationRoot)) 'project-rescue-all-report.json'
    Write-JsonFile -Path $reportPath -Value $report

    Write-Host ""
    Write-Host "Rescue all summary"
    Write-Host "  Destination : $([System.IO.Path]::GetFullPath($DestinationRoot))"
    Write-Host "  Valid files : $($validateReport.ValidFiles.Count)"
    Write-Host "  Unrecoverable: $unrecoverableCount"
    Write-Host "  Conclusion  : $($conclusionSummary.conclusion)"
    Write-Host "  Report      : $reportPath"

    return $report
}
