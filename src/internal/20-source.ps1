$ErrorActionPreference = 'Stop'

function Get-DirectoryRescueSourcePlan {
    param(
        [string]$SourceRoot,
        [object]$Config
    )

    $records = New-Object System.Collections.Generic.List[object]
    $skipped = New-Object System.Collections.Generic.List[object]
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($SourceRoot)

    while ($stack.Count -gt 0) {
        $current = $stack.Pop()

        try {
            $children = Get-ChildItem -LiteralPath $current -Force -ErrorAction Stop
        }
        catch {
            $relative = ConvertTo-RescueRelativePath -Root $SourceRoot -Path $current
            $skipped.Add((New-RescueSkippedRecord -Path $relative -Reason 'unreadable' -ItemType 'directory'))
            continue
        }

        foreach ($child in $children) {
            $relative = ConvertTo-RescueRelativePath -Root $SourceRoot -Path $child.FullName

            if ($child.PSIsContainer) {
                if (Test-RescuePathExcluded -RelativePath $relative -Config $Config -UseDefaultExcludes) {
                    $skipped.Add((New-RescueSkippedRecord -Path $relative -Reason 'excluded' -ItemType 'directory'))
                    continue
                }

                $stack.Push($child.FullName)
                continue
            }

            if (Test-RescuePathExcluded -RelativePath $relative -Config $Config -UseDefaultExcludes) {
                $skipped.Add((New-RescueSkippedRecord -Path $relative -Reason 'excluded' -FullPath $child.FullName))
                continue
            }

            if (-not (Test-RescuePathIncluded -RelativePath $relative -Config $Config)) {
                $skipped.Add((New-RescueSkippedRecord -Path $relative -Reason 'excluded' -FullPath $child.FullName))
                continue
            }

            try {
                if (Test-EsafeNetLock -Path $child.FullName) {
                    $skipped.Add((New-RescueSkippedRecord -Path $relative -Reason 'locked' -SourceKind 'directory' -Recovery 'unrecoverable-without-clean-copy' -FullPath $child.FullName))
                    continue
                }

                $sha256 = Get-FileSha256 -Path $child.FullName

                $records.Add([pscustomobject]@{
                    OriginalPath = $relative
                    SourceKind = 'directory'
                    SourcePath = $child.FullName
                    Repository = $null
                    ObjectId = $null
                    Size = $child.Length
                    Sha256 = $sha256
                })
            }
            catch {
                $skipped.Add((New-RescueSkippedRecord -Path $relative -Reason 'unreadable' -SourceKind 'directory' -FullPath $child.FullName))
            }
        }
    }

    return [pscustomobject]@{
        Files = @($records | Sort-Object OriginalPath)
        SkippedFiles = @($skipped | Sort-Object path)
    }
}

function Get-RescueSourcePlan {
    param(
        [string]$SourceRoot,
        [string]$SourceType,
        [string]$Ref
    )

    $source = [System.IO.Path]::GetFullPath($SourceRoot)

    if (-not (Test-Path -LiteralPath $source)) {
        throw "Source does not exist: $source"
    }

    $config = Read-RescueConfig -SourceRoot $source
    $resolvedType = Resolve-RescueSourceType -SourceRoot $source -SourceType $SourceType
    $detectedProjectTypes = Get-DetectedProjectTypes -SourceRoot $source

    switch ($resolvedType) {
        'Git' {
            $sourcePlan = Get-GitRescueSourcePlan -SourceRoot $source -Ref $Ref -Config $config
        }
        'Directory' {
            $sourcePlan = Get-DirectoryRescueSourcePlan -SourceRoot $source -Config $config
        }
        default {
            throw "Unsupported source type: $resolvedType"
        }
    }

    return [pscustomobject]@{
        Source = $source
        SourceType = $resolvedType
        DetectedProjectTypes = $detectedProjectTypes
        Config = $config
        Files = @($sourcePlan.Files)
        SkippedFiles = @($sourcePlan.SkippedFiles)
        Repository = $sourcePlan.Repository
        Ref = $Ref
    }
}

function Get-RescueRecordBytes {
    param([object]$Record)

    switch ($Record.SourceKind) {
        'git-head' {
            return Get-GitBlobBytes -Repository $Record.Repository -ObjectId $Record.ObjectId
        }
        default {
            return Get-FileBytes -Path $Record.SourcePath
        }
    }
}
