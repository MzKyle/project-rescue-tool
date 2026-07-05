$ErrorActionPreference = 'Stop'

function Invoke-GitText {
    param(
        [string]$Repository,
        [string[]]$Arguments
    )

    $processInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $processInfo.FileName = 'git'
    $processInfo.Arguments = Join-ProcessArguments (@('-C', $Repository) + $Arguments)
    $processInfo.RedirectStandardOutput = $true
    $processInfo.RedirectStandardError = $true
    $processInfo.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $processInfo.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    $processInfo.UseShellExecute = $false
    $processInfo.CreateNoWindow = $true

    $process = [System.Diagnostics.Process]::Start($processInfo)
    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()

    if ($process.ExitCode -ne 0) {
        throw "git $($Arguments -join ' ') failed: $stderr"
    }

    return $stdout
}

function Invoke-GitNoOutput {
    param(
        [string]$Repository,
        [string[]]$Arguments
    )

    $null = Invoke-GitText -Repository $Repository -Arguments $Arguments
}

function Resolve-RepositoryRoot {
    param([string]$RepositoryRoot)

    $resolved = [System.IO.Path]::GetFullPath($RepositoryRoot)

    if (-not (Test-Path -LiteralPath (Join-Path $resolved '.git'))) {
        throw "Repository root does not contain .git: $resolved"
    }

    return $resolved
}

function Get-GitBlobBytes {
    param(
        [string]$Repository,
        [string]$ObjectId
    )

    $processInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $processInfo.FileName = 'git'
    $processInfo.Arguments = Join-ProcessArguments @('-C', $Repository, 'cat-file', 'blob', $ObjectId)
    $processInfo.RedirectStandardOutput = $true
    $processInfo.RedirectStandardError = $true
    $processInfo.UseShellExecute = $false
    $processInfo.CreateNoWindow = $true

    $process = [System.Diagnostics.Process]::Start($processInfo)
    $memory = [System.IO.MemoryStream]::new()
    $process.StandardOutput.BaseStream.CopyTo($memory)
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()

    if ($process.ExitCode -ne 0) {
        throw "git cat-file blob $ObjectId failed: $stderr"
    }

    return $memory.ToArray()
}

function Get-GitBlobRecords {
    param(
        [string]$Repository,
        [string]$TreeRef
    )

    $raw = Invoke-GitText -Repository $Repository -Arguments @('-c', 'core.quotepath=false', 'ls-tree', '-r', '-l', '--full-tree', $TreeRef)
    $records = New-Object System.Collections.Generic.List[object]

    foreach ($line in ($raw -split "`r?`n")) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }

        if ($line -notmatch '^(\d+)\s+blob\s+([0-9a-fA-F]+)\s+(\d+|-)\t(.+)$') {
            throw "Cannot parse git ls-tree line: $line"
        }

        $records.Add([pscustomobject]@{
            Mode = $matches[1]
            ObjectId = $matches[2]
            Size = $matches[3]
            Path = $matches[4]
        })
    }

    return $records
}

function Get-GitWorktreeCandidatePaths {
    param([string]$Repository)

    $paths = @{}
    $modified = Invoke-GitText -Repository $Repository -Arguments @('-c', 'core.quotepath=false', 'ls-files', '-m')
    $untracked = Invoke-GitText -Repository $Repository -Arguments @('-c', 'core.quotepath=false', 'ls-files', '--others', '--exclude-standard')

    foreach ($line in ($modified -split "`r?`n")) {
        if (-not [string]::IsNullOrWhiteSpace($line)) {
            $paths[$line] = 'worktree-modified'
        }
    }

    foreach ($line in ($untracked -split "`r?`n")) {
        if (-not [string]::IsNullOrWhiteSpace($line)) {
            $paths[$line] = 'worktree-untracked'
        }
    }

    return $paths
}

function Get-GitRescueSourcePlan {
    param(
        [string]$SourceRoot,
        [string]$Ref,
        [object]$Config
    )

    $repository = Resolve-RepositoryRoot -RepositoryRoot $SourceRoot
    $recordsByPath = @{}
    $skipped = New-Object System.Collections.Generic.List[object]
    $headRecords = Get-GitBlobRecords -Repository $repository -TreeRef $Ref

    foreach ($record in $headRecords) {
        if (Test-RescuePathExcluded -RelativePath $record.Path -Config $Config) {
            $skipped.Add((New-RescueSkippedRecord -Path $record.Path -Reason 'excluded' -SourceKind 'git-head'))
            continue
        }

        if (-not (Test-RescuePathIncluded -RelativePath $record.Path -Config $Config)) {
            $skipped.Add((New-RescueSkippedRecord -Path $record.Path -Reason 'excluded' -SourceKind 'git-head'))
            continue
        }

        $recordsByPath[$record.Path] = [pscustomobject]@{
            OriginalPath = $record.Path
            SourceKind = 'git-head'
            SourcePath = $null
            Repository = $repository
            ObjectId = $record.ObjectId
            Size = [int64]$record.Size
            Sha256 = $null
        }
    }

    $worktreePaths = Get-GitWorktreeCandidatePaths -Repository $repository

    foreach ($relativePath in @($worktreePaths.Keys | Sort-Object)) {
        $sourceKind = $worktreePaths[$relativePath]
        $useDefaultExcludes = ($sourceKind -eq 'worktree-untracked')

        if (Test-RescuePathExcluded -RelativePath $relativePath -Config $Config -UseDefaultExcludes:$useDefaultExcludes) {
            $skipped.Add((New-RescueSkippedRecord -Path $relativePath -Reason 'excluded' -SourceKind $sourceKind))
            continue
        }

        if (-not (Test-RescuePathIncluded -RelativePath $relativePath -Config $Config)) {
            $skipped.Add((New-RescueSkippedRecord -Path $relativePath -Reason 'excluded' -SourceKind $sourceKind))
            continue
        }

        $sourcePath = Resolve-SafeChildPath -Root $repository -RelativePath $relativePath

        if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
            $skipped.Add((New-RescueSkippedRecord -Path $relativePath -Reason 'missing' -SourceKind $sourceKind))
            continue
        }

        try {
            if (Test-EsafeNetLock -Path $sourcePath) {
                $recovery = if ($recordsByPath.ContainsKey($relativePath)) { 'git-head-fallback' } else { 'unrecoverable-without-clean-copy' }
                $skipped.Add((New-RescueSkippedRecord -Path $relativePath -Reason 'locked' -SourceKind $sourceKind -Recovery $recovery -FullPath $sourcePath))
                continue
            }

            $item = Get-Item -LiteralPath $sourcePath -Force
            $recordsByPath[$relativePath] = [pscustomobject]@{
                OriginalPath = $relativePath
                SourceKind = $sourceKind
                SourcePath = $sourcePath
                Repository = $repository
                ObjectId = $null
                Size = $item.Length
                Sha256 = Get-FileSha256 -Path $sourcePath
            }
        }
        catch {
            $skipped.Add((New-RescueSkippedRecord -Path $relativePath -Reason 'unreadable' -SourceKind $sourceKind -FullPath $sourcePath))
        }
    }

    return [pscustomobject]@{
        Files = @($recordsByPath.Values | Sort-Object OriginalPath)
        SkippedFiles = @($skipped | Sort-Object path)
        Repository = $repository
        Ref = $Ref
    }
}
