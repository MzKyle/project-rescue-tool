param(
    [ValidateSet('help', 'scan', 'inspect', 'dry-run', 'recover', 'bundle', 'export', 'validate', 'restore', 'rescue', 'suffix-export', 'suffix-restore', 'self-test')]
    [string]$Command = 'help',

    [string]$Repo = '.',
    [string]$Ref = 'HEAD',
    [string]$Source = '',
    [string]$Destination = '',
    [string]$Bundle = '',
    [string]$Manifest = '',
    [string]$TransportExtension = '.rescue',

    [ValidateSet('Append', 'Replace', 'Encode')]
    [string]$SuffixMode = 'Encode',

    [ValidateSet('Auto', 'Git', 'Directory')]
    [string]$SourceType = 'Auto',

    [switch]$Force
)

$ErrorActionPreference = 'Stop'

$modulePath = Join-Path $PSScriptRoot 'src\ProjectRescue.psm1'
Import-Module $modulePath -Force

function Show-Help {
    Write-Host @'
Project Rescue Tool

Usage:
  powershell -ExecutionPolicy Bypass -File .\rescue.ps1 help
  powershell -ExecutionPolicy Bypass -File .\rescue.ps1 scan -Source <path>
  powershell -ExecutionPolicy Bypass -File .\rescue.ps1 inspect -Source <path> [-SourceType Auto]
  powershell -ExecutionPolicy Bypass -File .\rescue.ps1 dry-run -Source <path> [-SourceType Auto] [-Destination <transport-dir>]
  powershell -ExecutionPolicy Bypass -File .\rescue.ps1 export -Source <path> -Destination <transport-dir> [-SourceType Auto] [-SuffixMode Encode] [-TransportExtension .rescue] [-Force]
  powershell -ExecutionPolicy Bypass -File .\rescue.ps1 validate -Source <transport-dir> [-Manifest <manifest>]
  powershell -ExecutionPolicy Bypass -File .\rescue.ps1 rescue all -Source <path> -Destination <transport-dir> [-SourceType Auto] [-Force]
  powershell -ExecutionPolicy Bypass -File .\rescue.ps1 restore -Source <transport-dir> -Destination <path> [-Manifest <manifest>] [-Force]
  powershell -ExecutionPolicy Bypass -File .\rescue.ps1 recover -Repo <repo> -Destination <path> [-Ref HEAD] [-Force]
  powershell -ExecutionPolicy Bypass -File .\rescue.ps1 bundle -Repo <repo> -Bundle <file.bundle> [-Ref HEAD] [-Force]
  powershell -ExecutionPolicy Bypass -File .\rescue.ps1 suffix-export -Repo <repo> -Destination <path> [-SuffixMode Encode] [-TransportExtension .rescue] [-Force]
  powershell -ExecutionPolicy Bypass -File .\rescue.ps1 suffix-restore -Source <transport-dir> -Destination <path> [-Force]
  powershell -ExecutionPolicy Bypass -File .\rescue.ps1 self-test

PowerShell 7:
  pwsh ./rescue.ps1 inspect -Source <path>
  pwsh ./rescue.ps1 dry-run -Source <path>
  pwsh ./rescue.ps1 export -Source <path> -Destination <transport-dir> -Force
  pwsh ./rescue.ps1 validate -Source <transport-dir>
  pwsh ./rescue.ps1 rescue all -Source <path> -Destination <transport-dir> -Force
  pwsh ./rescue.ps1 restore -Source <transport-dir> -Destination <path> -Force
  pwsh ./rescue.ps1 self-test

Notes:
  - This tool reads authorized project data and checks for E-SafeNet LOCK markers.
  - Generic export supports Git repositories and ordinary project directories.
  - The suffix transport mode records original names in project-rescue-manifest.json.
  - Locked source files are skipped and reported as metadata only; the tool does not decrypt, bypass locks, or copy lock evidence.
  - If this machine rewrites files while they are created, use the bundle on a clean authorized machine.
'@
}

function Invoke-SelfTest {
    $testPath = Join-Path $PSScriptRoot 'tests\smoke.ps1'

    if (-not (Test-Path -LiteralPath $testPath -PathType Leaf)) {
        throw "Self-test script not found: $testPath"
    }

    & $testPath -ProjectRoot $PSScriptRoot
}

try {
    switch ($Command) {
    'help' {
        Show-Help
    }

    'scan' {
        $scanRoot = if ([string]::IsNullOrWhiteSpace($Source)) { $Repo } else { $Source }
        $null = Invoke-RescueScan -Root $scanRoot
    }

    'inspect' {
        $inspectRoot = if ([string]::IsNullOrWhiteSpace($Source)) { $Repo } else { $Source }
        $null = Invoke-RescueInspect -SourceRoot $inspectRoot -SourceType $SourceType -Ref $Ref
    }

    'dry-run' {
        if ([string]::IsNullOrWhiteSpace($Source)) {
            $Source = $Repo
        }

        if ([string]::IsNullOrWhiteSpace($Source)) {
            throw 'dry-run requires -Source'
        }

        $null = Invoke-ProjectDryRun -SourceRoot $Source -SourceType $SourceType -Ref $Ref -DestinationRoot $Destination -TransportExtension $TransportExtension -SuffixMode $SuffixMode
    }

    'recover' {
        if ([string]::IsNullOrWhiteSpace($Destination)) {
            throw 'recover requires -Destination'
        }

        $null = Restore-ProjectFromGitObjects -RepositoryRoot $Repo -Ref $Ref -DestinationRoot $Destination -Force:$Force
    }

    'bundle' {
        if ([string]::IsNullOrWhiteSpace($Bundle)) {
            throw 'bundle requires -Bundle'
        }

        $null = New-ProjectGitBundle -RepositoryRoot $Repo -Ref $Ref -BundlePath $Bundle -Force:$Force
    }

    'export' {
        if ([string]::IsNullOrWhiteSpace($Source)) {
            $Source = $Repo
        }

        if ([string]::IsNullOrWhiteSpace($Destination)) {
            throw 'export requires -Destination'
        }

        $null = Export-ProjectTransport -SourceRoot $Source -SourceType $SourceType -Ref $Ref -DestinationRoot $Destination -TransportExtension $TransportExtension -SuffixMode $SuffixMode -Force:$Force
    }

    'validate' {
        if ([string]::IsNullOrWhiteSpace($Source)) {
            throw 'validate requires -Source'
        }

        $null = Test-ProjectTransport -SourceRoot $Source -ManifestPath $Manifest
    }

    'rescue' {
        if ($Repo -ne 'all') {
            throw 'rescue requires the all subcommand. Example: rescue all -Source <path> -Destination <transport-dir>'
        }

        if ([string]::IsNullOrWhiteSpace($Source)) {
            throw 'rescue all requires -Source'
        }

        if ([string]::IsNullOrWhiteSpace($Destination)) {
            throw 'rescue all requires -Destination'
        }

        $null = Invoke-ProjectRescueAll -SourceRoot $Source -SourceType $SourceType -Ref $Ref -DestinationRoot $Destination -TransportExtension $TransportExtension -SuffixMode $SuffixMode -Force:$Force
    }

    'restore' {
        if ([string]::IsNullOrWhiteSpace($Source)) {
            throw 'restore requires -Source'
        }

        if ([string]::IsNullOrWhiteSpace($Destination)) {
            throw 'restore requires -Destination'
        }

        $null = Restore-ProjectTransport -SourceRoot $Source -DestinationRoot $Destination -ManifestPath $Manifest -Force:$Force
    }

    'suffix-export' {
        if ([string]::IsNullOrWhiteSpace($Destination)) {
            throw 'suffix-export requires -Destination'
        }

        $null = Export-ProjectSuffixTransport -RepositoryRoot $Repo -Ref $Ref -DestinationRoot $Destination -TransportExtension $TransportExtension -SuffixMode $SuffixMode -Force:$Force
    }

    'suffix-restore' {
        if ([string]::IsNullOrWhiteSpace($Source)) {
            throw 'suffix-restore requires -Source'
        }

        if ([string]::IsNullOrWhiteSpace($Destination)) {
            throw 'suffix-restore requires -Destination'
        }

        $null = Restore-ProjectSuffixTransport -SourceRoot $Source -DestinationRoot $Destination -ManifestPath $Manifest -Force:$Force
    }

    'self-test' {
        Invoke-SelfTest
    }
    }
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 2
}
