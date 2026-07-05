param(
    [string]$ProjectRoot = (Split-Path $PSScriptRoot -Parent)
)

$ErrorActionPreference = 'Stop'

$tool = Join-Path $ProjectRoot 'rescue.ps1'
$base = Join-Path ([System.IO.Path]::GetTempPath()) ('project-rescue-smoke-' + [guid]::NewGuid().ToString('N'))
$cleanup = $true

function Assert-True {
    param(
        [bool]$Condition,
        [string]$Message
    )

    if (-not $Condition) {
        throw $Message
    }
}

function Invoke-RescueTool {
    param([string[]]$Arguments)

    & powershell -NoProfile -ExecutionPolicy Bypass -File $tool @Arguments

    if ($LASTEXITCODE -ne 0) {
        throw "rescue.ps1 $($Arguments -join ' ') failed with exit code $LASTEXITCODE"
    }
}

function Invoke-RescueToolExpectFailure {
    param([string[]]$Arguments)

    $previousErrorActionPreference = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'

    try {
        $null = & powershell -NoProfile -ExecutionPolicy Bypass -File $tool @Arguments 2>&1
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }

    if ($LASTEXITCODE -eq 0) {
        throw "rescue.ps1 $($Arguments -join ' ') unexpectedly succeeded"
    }
}

function Read-Json {
    param([string]$Path)

    return Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
}

function Copy-DirectoryTree {
    param(
        [string]$Source,
        [string]$Destination
    )

    New-Item -ItemType Directory -Path $Destination -Force | Out-Null
    Get-ChildItem -LiteralPath $Source -Force | Copy-Item -Destination $Destination -Recurse -Force
}

try {
    New-Item -ItemType Directory -Path $base -Force | Out-Null
    Write-Host "Self-test workspace: $base"

    $directorySource = Join-Path $base 'directory-source'
    New-Item -ItemType Directory -Path (Join-Path $directorySource 'src') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $directorySource 'node_modules/pkg') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $directorySource 'package.json') -Value '{"scripts":{"build":"vite"}}' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $directorySource '.gitignore') -Value "cache/`n*.secret`n" -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $directorySource 'src/app.js') -Value 'console.log("clean directory");' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $directorySource 'src/space name.ts') -Value 'export const ok = true;' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $directorySource 'src/locked.py') -Value 'E-SafeNet test LOCK encrypted payload' -Encoding ASCII
    Set-Content -LiteralPath (Join-Path $directorySource 'src/token.secret') -Value 'secret' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $directorySource 'node_modules/pkg/generated.js') -Value 'generated' -Encoding UTF8

    $directoryDryRunDestination = Join-Path $base 'directory-dry-run-transport'
    Invoke-RescueTool -Arguments @('dry-run', '-Source', $directorySource, '-SourceType', 'Directory', '-Destination', $directoryDryRunDestination)
    $dryRunReportPath = Join-Path $directorySource 'project-rescue-dry-run-report.json'
    $dryRunReport = Read-Json -Path $dryRunReportPath
    Assert-True (-not (Test-Path -LiteralPath $directoryDryRunDestination)) 'Dry-run created a transport directory.'
    Assert-True (@($dryRunReport.PlannedFiles.path) -contains 'src/app.js') 'Dry-run missed src/app.js.'
    Assert-True (@($dryRunReport.UnrecoverableFiles | Where-Object { $_.path -eq 'src/locked.py' }).Count -eq 1) 'Dry-run did not mark locked file unrecoverable.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $directorySource 'src/locked.py.rescue'))) 'Dry-run copied locked file content.'

    $directoryTransport = Join-Path $base 'directory-transport'
    Invoke-RescueTool -Arguments @('export', '-Source', $directorySource, '-SourceType', 'Directory', '-Destination', $directoryTransport, '-Force')
    $directoryManifest = Read-Json -Path (Join-Path $directoryTransport 'project-rescue-manifest.json')

    Assert-True ($directoryManifest.format -eq 'project-rescue-transport/v2') 'Directory export did not create a v2 manifest.'
    Assert-True (@($directoryManifest.files.originalPath) -contains 'src/app.js') 'Directory export missed src/app.js.'
    Assert-True (@($directoryManifest.files.originalPath) -contains 'src/space name.ts') 'Directory export missed a file with spaces.'
    Assert-True (-not (@($directoryManifest.files.originalPath) -contains 'src/locked.py')) 'Directory export included a locked source file.'
    Assert-True (-not (@($directoryManifest.files.originalPath) -contains 'src/token.secret')) 'Directory export ignored .gitignore *.secret incorrectly.'
    Assert-True (@($directoryManifest.skippedFiles | Where-Object { $_.path -eq 'src/locked.py' -and $_.reason -eq 'locked' }).Count -eq 1) 'Directory locked file was not reported.'
    Assert-True (@($directoryManifest.skippedFiles | Where-Object { $_.path -eq 'node_modules' -and $_.reason -eq 'excluded' }).Count -eq 1) 'Directory generated folder was not excluded.'

    Invoke-RescueTool -Arguments @('validate', '-Source', $directoryTransport)
    $directoryValidateReport = Read-Json -Path (Join-Path $directoryTransport 'project-rescue-validate-report.json')
    Assert-True (@($directoryValidateReport.ValidFiles).Count -eq @($directoryManifest.files).Count) 'Directory validate did not mark all transport files valid.'
    Assert-True ($directoryValidateReport.RecoveryConclusion -eq 'unrecoverable-without-clean-copy') 'Directory validate did not preserve unrecoverable source conclusion.'

    $firstTransportPath = @($directoryManifest.files.transportPath)[0]
    $missingTransport = Join-Path $base 'missing-transport'
    Copy-DirectoryTree -Source $directoryTransport -Destination $missingTransport
    Remove-Item -LiteralPath (Join-Path $missingTransport ($firstTransportPath -replace '/', [System.IO.Path]::DirectorySeparatorChar)) -Force
    Invoke-RescueToolExpectFailure -Arguments @('validate', '-Source', $missingTransport)

    $mismatchTransport = Join-Path $base 'mismatch-transport'
    Copy-DirectoryTree -Source $directoryTransport -Destination $mismatchTransport
    Set-Content -LiteralPath (Join-Path $mismatchTransport ($firstTransportPath -replace '/', [System.IO.Path]::DirectorySeparatorChar)) -Value 'tampered' -Encoding UTF8
    Invoke-RescueToolExpectFailure -Arguments @('validate', '-Source', $mismatchTransport)

    $lockedTransport = Join-Path $base 'locked-transport'
    Copy-DirectoryTree -Source $directoryTransport -Destination $lockedTransport
    Set-Content -LiteralPath (Join-Path $lockedTransport ($firstTransportPath -replace '/', [System.IO.Path]::DirectorySeparatorChar)) -Value 'E-SafeNet test LOCK transport payload' -Encoding ASCII
    Invoke-RescueToolExpectFailure -Arguments @('validate', '-Source', $lockedTransport)

    $rescueAllTransport = Join-Path $base 'directory-all-transport'
    Invoke-RescueTool -Arguments @('rescue', 'all', '-Source', $directorySource, '-SourceType', 'Directory', '-Destination', $rescueAllTransport, '-Force')
    Assert-True (Test-Path -LiteralPath (Join-Path $rescueAllTransport 'project-rescue-all-report.json')) 'rescue all did not write its summary report.'
    Assert-True (Test-Path -LiteralPath (Join-Path $rescueAllTransport 'project-rescue-validate-report.json')) 'rescue all did not validate the transport.'

    $directoryRestore = Join-Path $base 'directory-restored'
    Invoke-RescueTool -Arguments @('restore', '-Source', $directoryTransport, '-Destination', $directoryRestore, '-Force')
    Assert-True (Test-Path -LiteralPath (Join-Path $directoryRestore 'src/app.js')) 'Directory restore missed src/app.js.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $directoryRestore 'src/locked.py'))) 'Directory restore recreated a locked source file.'

    $configSource = Join-Path $base 'config-source'
    New-Item -ItemType Directory -Path (Join-Path $configSource 'src') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $configSource 'src/keep.txt') -Value 'keep' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $configSource 'src/drop.tmp') -Value 'drop' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $configSource 'root.txt') -Value 'root' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $configSource 'rescue.config.json') -Value '{"include":["src/**"],"exclude":["*.tmp"],"transportExtension":".safe","suffixMode":"Append"}' -Encoding UTF8

    $configTransport = Join-Path $base 'config-transport'
    Invoke-RescueTool -Arguments @('export', '-Source', $configSource, '-SourceType', 'Directory', '-Destination', $configTransport, '-Force')
    $configManifest = Read-Json -Path (Join-Path $configTransport 'project-rescue-manifest.json')
    Assert-True (@($configManifest.files.originalPath) -contains 'src/keep.txt') 'Config include missed src/keep.txt.'
    Assert-True (-not (@($configManifest.files.originalPath) -contains 'src/drop.tmp')) 'Config exclude included src/drop.tmp.'
    Assert-True (-not (@($configManifest.files.originalPath) -contains 'root.txt')) 'Config include incorrectly included root.txt.'
    Assert-True ($configManifest.transportExtension -eq '.safe') 'Config transportExtension was not applied.'
    Assert-True ($configManifest.suffixMode -eq 'Append') 'Config suffixMode was not applied.'

    $gitSource = Join-Path $base 'git-source'
    New-Item -ItemType Directory -Path (Join-Path $gitSource 'src') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $gitSource 'package.json') -Value '{"dependencies":{"electron":"latest"}}' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $gitSource 'src/main.js') -Value 'console.log("head");' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $gitSource '.gitignore') -Value "ignored.tmp`n" -Encoding UTF8
    & git -C $gitSource init | Out-Null
    & git -C $gitSource config user.email smoke@example.invalid | Out-Null
    & git -C $gitSource config user.name Smoke | Out-Null
    & git -C $gitSource add . | Out-Null
    & git -C $gitSource commit -m init | Out-Null

    Set-Content -LiteralPath (Join-Path $gitSource 'src/main.js') -Value 'console.log("worktree");' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $gitSource 'src/new.js') -Value 'console.log("new");' -Encoding UTF8
    Set-Content -LiteralPath (Join-Path $gitSource 'src/locked.py') -Value 'E-SafeNet test LOCK encrypted payload' -Encoding ASCII
    New-Item -ItemType Directory -Path (Join-Path $gitSource 'node_modules/pkg') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $gitSource 'node_modules/pkg/generated.js') -Value 'generated' -Encoding UTF8

    Invoke-RescueTool -Arguments @('inspect', '-Source', $gitSource, '-SourceType', 'Git')

    $gitTransport = Join-Path $base 'git-transport'
    Invoke-RescueTool -Arguments @('export', '-Source', $gitSource, '-SourceType', 'Git', '-Destination', $gitTransport, '-Force')
    Invoke-RescueTool -Arguments @('validate', '-Source', $gitTransport)
    $gitManifest = Read-Json -Path (Join-Path $gitTransport 'project-rescue-manifest.json')
    Assert-True (@($gitManifest.files | Where-Object { $_.originalPath -eq 'src/main.js' -and $_.sourceKind -eq 'worktree-modified' }).Count -eq 1) 'Git export did not prefer clean modified worktree content.'
    Assert-True (@($gitManifest.files | Where-Object { $_.originalPath -eq 'src/new.js' -and $_.sourceKind -eq 'worktree-untracked' }).Count -eq 1) 'Git export missed clean untracked content.'
    Assert-True (@($gitManifest.skippedFiles | Where-Object { $_.path -eq 'src/locked.py' -and $_.reason -eq 'locked' }).Count -eq 1) 'Git locked untracked file was not reported.'

    $gitRestore = Join-Path $base 'git-restored'
    Invoke-RescueTool -Arguments @('suffix-restore', '-Source', $gitTransport, '-Destination', $gitRestore, '-Force')
    Assert-True ((Get-Content -LiteralPath (Join-Path $gitRestore 'src/main.js') -Raw) -match 'worktree') 'Git restore did not contain modified worktree content.'
    Assert-True (Test-Path -LiteralPath (Join-Path $gitRestore 'src/new.js')) 'Git restore missed untracked content.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $gitRestore 'src/locked.py'))) 'Git restore recreated a locked untracked file.'

    $legacyTransport = Join-Path $base 'legacy-transport'
    $legacyRestore = Join-Path $base 'legacy-restored'
    Invoke-RescueTool -Arguments @('suffix-export', '-Repo', $gitSource, '-Destination', $legacyTransport, '-Force')
    Invoke-RescueTool -Arguments @('validate', '-Source', $legacyTransport)
    Invoke-RescueTool -Arguments @('restore', '-Source', $legacyTransport, '-Destination', $legacyRestore, '-Force')
    Assert-True (Test-Path -LiteralPath (Join-Path $legacyRestore 'src/main.js')) 'Legacy v1 transport restore missed a committed file.'

    $packageOutput = Join-Path $base 'packages'
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $ProjectRoot 'scripts\package.ps1') -OutputDirectory $packageOutput -Version '0.4-smoke'

    if ($LASTEXITCODE -ne 0) {
        throw "package.ps1 failed with exit code $LASTEXITCODE"
    }

    $zipPath = Join-Path $packageOutput 'project-rescue-tool-v0.4-smoke.zip'
    $hashPath = "$zipPath.sha256"
    Assert-True (Test-Path -LiteralPath $zipPath) 'Package ZIP was not created.'
    Assert-True (Test-Path -LiteralPath $hashPath) 'Package SHA-256 file was not created.'

    $expandedPackage = Join-Path $base 'expanded-package'
    Expand-Archive -LiteralPath $zipPath -DestinationPath $expandedPackage -Force
    Assert-True (Test-Path -LiteralPath (Join-Path $expandedPackage 'rescue.cmd')) 'Package missed rescue.cmd.'
    Assert-True (Test-Path -LiteralPath (Join-Path $expandedPackage 'rescue.ps1')) 'Package missed rescue.ps1.'
    Assert-True (Test-Path -LiteralPath (Join-Path $expandedPackage 'src\ProjectRescue.psm1')) 'Package missed src.'
    Assert-True (Test-Path -LiteralPath (Join-Path $expandedPackage 'tests\smoke.ps1')) 'Package missed tests.'
    Assert-True (Test-Path -LiteralPath (Join-Path $expandedPackage 'README.md')) 'Package missed README.'
    Assert-True (Test-Path -LiteralPath (Join-Path $expandedPackage 'RELEASE.md')) 'Package missed RELEASE.md.'
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $expandedPackage 'out'))) 'Package included generated out directory.'

    Write-Host 'Self-test passed.'
}
catch {
    $cleanup = $false
    Write-Host "Self-test failed. Workspace preserved: $base"
    throw
}
finally {
    if ($cleanup -and $base.StartsWith([System.IO.Path]::GetTempPath(), [System.StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $base)) {
        Remove-Item -LiteralPath $base -Recurse -Force
    }
}
