$ErrorActionPreference = 'Stop'

$internalRoot = Join-Path $PSScriptRoot 'internal'
$internalScripts = @(
    '00-core.ps1',
    '10-git.ps1',
    '20-source.ps1',
    '25-report.ps1',
    '30-transport.ps1',
    '40-commands.ps1'
)

foreach ($scriptName in $internalScripts) {
    $scriptPath = Join-Path $internalRoot $scriptName

    if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
        throw "ProjectRescue internal script not found: $scriptPath"
    }

    . $scriptPath
}

Export-ModuleMember -Function `
    Invoke-RescueScan, `
    Invoke-RescueInspect, `
    Restore-ProjectFromGitObjects, `
    New-ProjectGitBundle, `
    Export-ProjectSuffixTransport, `
    Restore-ProjectSuffixTransport, `
    Export-ProjectTransport, `
    Restore-ProjectTransport, `
    Test-ProjectTransport, `
    Invoke-ProjectDryRun, `
    Invoke-ProjectRescueAll
