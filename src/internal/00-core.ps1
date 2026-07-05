$ErrorActionPreference = 'Stop'

function Join-ProcessArguments {
    param([string[]]$Arguments)

    $quoted = foreach ($argument in $Arguments) {
        if ($argument -notmatch '[\s"]') {
            $argument
        }
        else {
            '"' + ($argument -replace '"', '\"') + '"'
        }
    }

    return ($quoted -join ' ')
}

function Resolve-SafeChildPath {
    param(
        [string]$Root,
        [string]$RelativePath
    )

    $normalizedRelativePath = $RelativePath -replace '\\', '/'
    $pathSegments = $normalizedRelativePath -split '/'

    if ([System.IO.Path]::IsPathRooted($RelativePath) -or ($pathSegments | Where-Object { $_ -eq '..' -or $_ -eq '' })) {
        throw "Unsafe relative path: $RelativePath"
    }

    $localRelativePath = $normalizedRelativePath -replace '/', [System.IO.Path]::DirectorySeparatorChar
    $candidate = [System.IO.Path]::GetFullPath((Join-Path $Root $localRelativePath))
    $rootFull = [System.IO.Path]::GetFullPath($Root)

    if (-not $rootFull.EndsWith([System.IO.Path]::DirectorySeparatorChar)) {
        $rootFull += [System.IO.Path]::DirectorySeparatorChar
    }

    if (-not $candidate.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Path escaped destination: $RelativePath"
    }

    return $candidate
}

function Initialize-CleanDirectory {
    param(
        [string]$Path,
        [switch]$Force
    )

    $fullPath = [System.IO.Path]::GetFullPath($Path)

    if (Test-Path -LiteralPath $fullPath) {
        $itemCount = @(Get-ChildItem -LiteralPath $fullPath -Force).Count

        if ($itemCount -gt 0 -and -not $Force) {
            throw "Destination exists and is not empty: $fullPath. Use -Force to replace it."
        }

        if ($Force) {
            Remove-Item -LiteralPath $fullPath -Recurse -Force
        }
    }

    New-Item -ItemType Directory -Path $fullPath -Force | Out-Null
    return $fullPath
}

function Get-Sha256FromBytes {
    param([byte[]]$Bytes)

    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    $hash = $sha256.ComputeHash($Bytes)
    return ([System.BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
}

function Get-FileBytes {
    param([string]$Path)

    return [System.IO.File]::ReadAllBytes($Path)
}

function Get-FileSha256 {
    param([string]$Path)

    return Get-Sha256FromBytes -Bytes (Get-FileBytes -Path $Path)
}

function ConvertTo-NormalizedLineEndingBytes {
    param([byte[]]$Bytes)

    $memory = [System.IO.MemoryStream]::new()

    for ($index = 0; $index -lt $Bytes.Length; $index += 1) {
        $byte = $Bytes[$index]

        if ($byte -eq 13) {
            if (($index + 1) -lt $Bytes.Length -and $Bytes[$index + 1] -eq 10) {
                $index += 1
            }

            $memory.WriteByte(10)
            continue
        }

        $memory.WriteByte($byte)
    }

    return $memory.ToArray()
}

function Test-EsafeNetLock {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $false
    }

    $stream = [System.IO.File]::OpenRead($Path)
    try {
        $length = [Math]::Min(128, [int]$stream.Length)
        $buffer = New-Object byte[] $length
        $read = $stream.Read($buffer, 0, $length)
        $head = [System.Text.Encoding]::ASCII.GetString($buffer, 0, $read)
        return ($head.Contains('E-SafeNet') -and $head.Contains('LOCK'))
    }
    finally {
        $stream.Dispose()
    }
}

function Write-JsonFile {
    param(
        [string]$Path,
        [object]$Value
    )

    $json = $Value | ConvertTo-Json -Depth 8
    [System.IO.File]::WriteAllText($Path, "$json`n", [System.Text.Encoding]::UTF8)
}

function ConvertTo-RescueRelativePath {
    param(
        [string]$Root,
        [string]$Path
    )

    $rootFull = [System.IO.Path]::GetFullPath($Root)
    $pathFull = [System.IO.Path]::GetFullPath($Path)

    if (-not $rootFull.EndsWith([System.IO.Path]::DirectorySeparatorChar)) {
        $rootFull += [System.IO.Path]::DirectorySeparatorChar
    }

    if (-not $pathFull.StartsWith($rootFull, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Path is not under root: $Path"
    }

    return ($pathFull.Substring($rootFull.Length) -replace '\\', '/')
}

function Get-RescueDefaultExcludePatterns {
    return @(
        '.git/**',
        '.hg/**',
        '.svn/**',
        'node_modules/**',
        'bower_components/**',
        'dist/**',
        'build/**',
        'out/**',
        '.next/**',
        '.nuxt/**',
        'coverage/**',
        '.cache/**',
        '.turbo/**',
        '__pycache__/**',
        '.pytest_cache/**',
        '.mypy_cache/**',
        '.ruff_cache/**',
        'target/**',
        'bin/**',
        'obj/**',
        'vendor/**',
        '.venv/**',
        'venv/**',
        'env/**',
        'project-rescue-*.json'
    )
}

function ConvertTo-PatternArray {
    param([object]$Value)

    if ($null -eq $Value) {
        return @()
    }

    return @($Value) | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) } | ForEach-Object {
        ([string]$_) -replace '\\', '/'
    }
}

function Get-RescueGitIgnorePatterns {
    param([string]$SourceRoot)

    $gitIgnorePath = Join-Path $SourceRoot '.gitignore'
    $patterns = New-Object System.Collections.Generic.List[string]

    if (-not (Test-Path -LiteralPath $gitIgnorePath -PathType Leaf)) {
        return @()
    }

    $lines = Get-Content -LiteralPath $gitIgnorePath -Encoding UTF8

    foreach ($line in $lines) {
        $pattern = ([string]$line).Trim()

        if ([string]::IsNullOrWhiteSpace($pattern) -or $pattern.StartsWith('#') -or $pattern.StartsWith('!')) {
            continue
        }

        $pattern = ($pattern -replace '\\', '/').TrimStart('/')

        if ($pattern.EndsWith('/')) {
            $pattern = "$($pattern.TrimEnd('/'))/**"
        }

        if (-not [string]::IsNullOrWhiteSpace($pattern)) {
            $patterns.Add($pattern)
        }
    }

    return @($patterns)
}

function Read-RescueConfig {
    param([string]$SourceRoot)

    $configPath = Join-Path $SourceRoot 'rescue.config.json'
    $config = [pscustomobject]@{
        Path = $configPath
        Exists = $false
        Include = @()
        Exclude = @()
        GitIgnore = @(Get-RescueGitIgnorePatterns -SourceRoot $SourceRoot)
        TransportExtension = $null
        SuffixMode = $null
    }

    if (-not (Test-Path -LiteralPath $configPath -PathType Leaf)) {
        return $config
    }

    $json = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $propertyNames = @($json.PSObject.Properties.Name)

    $config.Exists = $true

    if ($propertyNames -contains 'include') {
        $config.Include = @(ConvertTo-PatternArray -Value $json.include)
    }

    if ($propertyNames -contains 'exclude') {
        $config.Exclude = @(ConvertTo-PatternArray -Value $json.exclude)
    }

    if ($propertyNames -contains 'transportExtension' -and -not [string]::IsNullOrWhiteSpace($json.transportExtension)) {
        $config.TransportExtension = [string]$json.transportExtension
    }

    if ($propertyNames -contains 'suffixMode' -and -not [string]::IsNullOrWhiteSpace($json.suffixMode)) {
        $config.SuffixMode = [string]$json.suffixMode
    }

    return $config
}

function Test-RescuePathPattern {
    param(
        [string]$RelativePath,
        [string]$Pattern
    )

    $path = ($RelativePath -replace '\\', '/').TrimStart('/')
    $patternText = ($Pattern -replace '\\', '/').TrimStart('/')

    if ([string]::IsNullOrWhiteSpace($patternText)) {
        return $false
    }

    if ($patternText.EndsWith('/**')) {
        $directoryPattern = $patternText.Substring(0, $patternText.Length - 3).TrimEnd('/')

        if ($path -eq $directoryPattern -or
            $path -like "$directoryPattern/*" -or
            $path -like "*/$directoryPattern" -or
            $path -like "*/$directoryPattern/*") {
            return $true
        }
    }

    if ($path -like $patternText -or $path -like "*/$patternText") {
        return $true
    }

    if ($patternText -notmatch '/') {
        $leaf = Split-Path $path -Leaf
        return ($leaf -like $patternText)
    }

    return $false
}

function Test-RescuePathExcluded {
    param(
        [string]$RelativePath,
        [object]$Config,
        [switch]$UseDefaultExcludes
    )

    $patterns = New-Object System.Collections.Generic.List[string]

    if ($UseDefaultExcludes) {
        foreach ($pattern in (Get-RescueDefaultExcludePatterns)) {
            $patterns.Add($pattern)
        }
    }

    foreach ($pattern in @($Config.Exclude)) {
        $patterns.Add($pattern)
    }

    if ($UseDefaultExcludes) {
        foreach ($pattern in @($Config.GitIgnore)) {
            $patterns.Add($pattern)
        }
    }

    foreach ($pattern in $patterns) {
        if (Test-RescuePathPattern -RelativePath $RelativePath -Pattern $pattern) {
            return $true
        }
    }

    return $false
}

function Test-RescuePathIncluded {
    param(
        [string]$RelativePath,
        [object]$Config
    )

    $includePatterns = @($Config.Include)

    if ($includePatterns.Count -eq 0) {
        return $true
    }

    foreach ($pattern in $includePatterns) {
        if (Test-RescuePathPattern -RelativePath $RelativePath -Pattern $pattern) {
            return $true
        }
    }

    return $false
}

function New-RescueSkippedRecord {
    param(
        [string]$Path,
        [string]$Reason,
        [string]$ItemType = 'file',
        [string]$SourceKind = '',
        [string]$Recovery = '',
        [string]$FullPath = ''
    )

    $length = $null
    $sha256 = $null

    if (-not [string]::IsNullOrWhiteSpace($FullPath) -and (Test-Path -LiteralPath $FullPath -PathType Leaf)) {
        try {
            $item = Get-Item -LiteralPath $FullPath -Force
            $length = $item.Length
            $sha256 = Get-FileSha256 -Path $FullPath
        }
        catch {
            $sha256 = $null
        }
    }

    return [pscustomobject]@{
        path = $Path
        reason = $Reason
        itemType = $ItemType
        sourceKind = $SourceKind
        recovery = $Recovery
        size = $length
        sha256 = $sha256
    }
}

function Get-DetectedProjectTypes {
    param([string]$SourceRoot)

    $types = New-Object System.Collections.Generic.List[string]

    function Add-TypeIfMissing {
        param([string]$Name)

        if (-not $types.Contains($Name)) {
            $types.Add($Name)
        }
    }

    function Test-RootFile {
        param([string]$Name)
        return (Test-Path -LiteralPath (Join-Path $SourceRoot $Name) -PathType Leaf)
    }

    if (Test-RootFile -Name 'package.json') {
        Add-TypeIfMissing -Name 'Node.js'

        try {
            $packageText = Get-Content -LiteralPath (Join-Path $SourceRoot 'package.json') -Raw -Encoding UTF8

            if ($packageText -match '"electron"') {
                Add-TypeIfMissing -Name 'Electron'
            }
        }
        catch {
        }
    }

    if ((Test-RootFile -Name 'electron.vite.config.ts') -or (Test-RootFile -Name 'electron-builder.yml')) {
        Add-TypeIfMissing -Name 'Electron'
    }

    if ((Test-RootFile -Name 'pyproject.toml') -or (Test-RootFile -Name 'requirements.txt') -or (Test-RootFile -Name 'setup.py')) {
        Add-TypeIfMissing -Name 'Python'
    }

    if ((Test-RootFile -Name 'pom.xml') -or (Test-RootFile -Name 'build.gradle') -or (Test-RootFile -Name 'settings.gradle')) {
        Add-TypeIfMissing -Name 'Java'
    }

    if (Test-RootFile -Name 'go.mod') {
        Add-TypeIfMissing -Name 'Go'
    }

    if (Test-RootFile -Name 'Cargo.toml') {
        Add-TypeIfMissing -Name 'Rust'
    }

    if ((Get-ChildItem -LiteralPath $SourceRoot -Force -File -Filter '*.sln' -ErrorAction SilentlyContinue | Select-Object -First 1) -or
        (Get-ChildItem -LiteralPath $SourceRoot -Force -File -Filter '*.csproj' -ErrorAction SilentlyContinue | Select-Object -First 1)) {
        Add-TypeIfMissing -Name '.NET'
    }

    if ($types.Count -eq 0) {
        Add-TypeIfMissing -Name 'Generic'
    }

    return @($types)
}

function Resolve-RescueSourceType {
    param(
        [string]$SourceRoot,
        [string]$SourceType
    )

    if ($SourceType -ne 'Auto') {
        return $SourceType
    }

    if (Test-Path -LiteralPath (Join-Path $SourceRoot '.git')) {
        return 'Git'
    }

    return 'Directory'
}
