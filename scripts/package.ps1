param(
    [string]$ProjectRoot = (Split-Path $PSScriptRoot -Parent),
    [string]$OutputDirectory = '',
    [string]$Version = ''
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
    $OutputDirectory = Join-Path $ProjectRoot 'dist'
}

if ([string]::IsNullOrWhiteSpace($Version)) {
    $versionPath = Join-Path $ProjectRoot 'VERSION'

    if (Test-Path -LiteralPath $versionPath -PathType Leaf) {
        $Version = (Get-Content -LiteralPath $versionPath -Raw).Trim()
    }
    else {
        $Version = '0.0.0'
    }
}

$packageName = "project-rescue-tool-v$Version"
$zipPath = Join-Path ([System.IO.Path]::GetFullPath($OutputDirectory)) "$packageName.zip"
$hashPath = "$zipPath.sha256"
$stagingRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('project-rescue-package-' + [guid]::NewGuid().ToString('N'))
$packageRoot = Join-Path $stagingRoot $packageName

$itemsToCopy = @(
    'rescue.cmd',
    'rescue.ps1',
    'src',
    'tests',
    'scripts',
    'README.md',
    'RELEASE.md',
    'VERSION'
)

try {
    New-Item -ItemType Directory -Path $packageRoot -Force | Out-Null
    New-Item -ItemType Directory -Path ([System.IO.Path]::GetFullPath($OutputDirectory)) -Force | Out-Null

    foreach ($item in $itemsToCopy) {
        $sourcePath = Join-Path $ProjectRoot $item

        if (-not (Test-Path -LiteralPath $sourcePath)) {
            throw "Release item not found: $sourcePath"
        }

        Copy-Item -LiteralPath $sourcePath -Destination (Join-Path $packageRoot $item) -Recurse -Force
    }

    if (Test-Path -LiteralPath $zipPath) {
        Remove-Item -LiteralPath $zipPath -Force
    }

    if (Test-Path -LiteralPath $hashPath) {
        Remove-Item -LiteralPath $hashPath -Force
    }

    Compress-Archive -Path (Join-Path $packageRoot '*') -DestinationPath $zipPath -Force
    $hash = Get-FileHash -LiteralPath $zipPath -Algorithm SHA256
    [System.IO.File]::WriteAllText($hashPath, "$($hash.Hash.ToLowerInvariant())  $([System.IO.Path]::GetFileName($zipPath))`n", [System.Text.Encoding]::UTF8)

    Write-Host "Package created"
    Write-Host "  Zip   : $zipPath"
    Write-Host "  SHA256: $hashPath"

    return [pscustomobject]@{
        Version = $Version
        Zip = $zipPath
        Sha256 = $hashPath
    }
}
finally {
    if ($stagingRoot.StartsWith([System.IO.Path]::GetTempPath(), [System.StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $stagingRoot)) {
        Remove-Item -LiteralPath $stagingRoot -Recurse -Force
    }
}
