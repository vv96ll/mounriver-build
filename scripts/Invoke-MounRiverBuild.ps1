param(
    [Parameter(Position = 0)]
    [string]$ProjectPath = ".",

    [string]$IdeRoot = "C:\MounRiver\MounRiver_Studio2",

    [ValidateSet("build", "clean", "rebuild")]
    [string]$Target = "build",

    [int]$Jobs = 0,

    [string]$Makefile,

    [string[]]$ExtraMakeArgs = @(),

    [switch]$SkipPrerequisiteCheck,

    [switch]$VerboseOutput
)

$ErrorActionPreference = "Stop"

function Resolve-ExistingPath {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Path not found: $Path"
    }
    return (Resolve-Path -LiteralPath $Path).Path
}

function Find-UpwardFile {
    param(
        [string]$Start,
        [string]$Name
    )
    $item = Get-Item -LiteralPath $Start
    $dir = if ($item.PSIsContainer) { $item.FullName } else { $item.Directory.FullName }

    while ($dir) {
        $candidate = Join-Path $dir $Name
        if (Test-Path -LiteralPath $candidate) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
        $parent = Split-Path -Parent $dir
        if ($parent -eq $dir) { break }
        $dir = $parent
    }
    return $null
}

function Find-FirstProjectMarker {
    param([string]$Root)
    $patterns = @("*.wvproj", "*.mrs-workspace", "CMakeLists.txt")
    foreach ($pattern in $patterns) {
        $found = Get-ChildItem -LiteralPath $Root -Recurse -File -Filter $pattern -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($found) { return $found.FullName }
    }
    return $null
}

$resolvedProjectPath = Resolve-ExistingPath $ProjectPath
$resolvedIdeRoot = Resolve-ExistingPath $IdeRoot
$resourcesRoot = Join-Path $resolvedIdeRoot "resources\app\resources\win32"
$makeExe = Join-Path $resourcesRoot "others\Build_Tools\Make\bin\make.exe"

if (-not $SkipPrerequisiteCheck) {
    $preflightScript = Join-Path $PSScriptRoot "Test-MounRiverPrerequisites.ps1"
    if (Test-Path -LiteralPath $preflightScript -PathType Leaf) {
        $preflightArgs = @{
            IdeRoot = $resolvedIdeRoot
            ProjectPath = $resolvedProjectPath
            Quiet = $true
        }
        if ($Makefile) {
            $preflightArgs.Makefile = $Makefile
        }
        & $preflightScript @preflightArgs
        if ($LASTEXITCODE -ne 0) {
            throw "MounRiver prerequisite check failed. Run `"$preflightScript`" -IdeRoot `"$resolvedIdeRoot`" -ProjectPath `"$resolvedProjectPath`" for details."
        }
    }
}

if (-not (Test-Path -LiteralPath $makeExe)) {
    throw "MounRiver make.exe not found at $makeExe"
}

$toolPaths = @(
    (Join-Path $resourcesRoot "others\Build_Tools\Make\bin"),
    (Join-Path $resourcesRoot "components\WCH\Toolchain\RISC-V Embedded GCC\bin"),
    (Join-Path $resourcesRoot "components\WCH\Toolchain\RISC-V Embedded GCC12\bin"),
    (Join-Path $resourcesRoot "components\WCH\Toolchain\RISC-V Embedded GCC15\bin"),
    (Join-Path $resourcesRoot "components\WCH\Toolchain\arm-none-eabi-gcc\bin"),
    (Join-Path $resourcesRoot "components\WCH\OpenOCD\OpenOCD\bin")
) | Where-Object { Test-Path -LiteralPath $_ }

$env:PATH = (($toolPaths + ($env:PATH -split [IO.Path]::PathSeparator)) -join [IO.Path]::PathSeparator)

if ($Makefile) {
    $makefilePath = Resolve-ExistingPath $Makefile
} else {
    $makefilePath = Find-UpwardFile -Start $resolvedProjectPath -Name "Makefile"
    if (-not $makefilePath) {
        $item = Get-Item -LiteralPath $resolvedProjectPath
        $searchRoot = if ($item.PSIsContainer) { $item.FullName } else { $item.Directory.FullName }
        $makefile = Get-ChildItem -LiteralPath $searchRoot -Recurse -File -Filter "Makefile" -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($makefile) { $makefilePath = $makefile.FullName }
    }
}

if (-not $makefilePath) {
    $marker = Find-FirstProjectMarker -Root (if ((Get-Item -LiteralPath $resolvedProjectPath).PSIsContainer) { $resolvedProjectPath } else { (Get-Item -LiteralPath $resolvedProjectPath).Directory.FullName })
    if ($marker) {
        throw "No Makefile found. Project marker exists at $marker. Generate/export build files in MounRiver Studio 2 first, then rerun this script."
    }
    throw "No Makefile, .wvproj, .mrs-workspace, or CMakeLists.txt found under $resolvedProjectPath"
}

$buildDir = Split-Path -Parent $makefilePath
$makeArgs = @("-f", $makefilePath)
if ($Jobs -gt 0) {
    $makeArgs += "-j$Jobs"
}
if ($Target -eq "clean") {
    $makeArgs += "clean"
} elseif ($Target -eq "rebuild") {
    $cleanArgs = @("-f", $makefilePath, "clean")
    if ($VerboseOutput) {
        Write-Host "IDE root: $resolvedIdeRoot"
        Write-Host "Build dir: $buildDir"
        Write-Host "make.exe: $makeExe"
        Write-Host "PATH entries:"
        $toolPaths | ForEach-Object { Write-Host "  $_" }
        Write-Host "Command: `"$makeExe`" $($cleanArgs -join ' ')"
    }
    Push-Location $buildDir
    try {
        & $makeExe @cleanArgs
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    } finally {
        Pop-Location
    }
} elseif ($ExtraMakeArgs.Count -eq 0) {
    $makeArgs += "all"
}
$makeArgs += $ExtraMakeArgs

if ($VerboseOutput) {
    Write-Host "IDE root: $resolvedIdeRoot"
    Write-Host "Build dir: $buildDir"
    Write-Host "make.exe: $makeExe"
    Write-Host "PATH entries:"
    $toolPaths | ForEach-Object { Write-Host "  $_" }
    Write-Host "Command: `"$makeExe`" $($makeArgs -join ' ')"
}

Push-Location $buildDir
try {
    & $makeExe @makeArgs
    $exitCode = $LASTEXITCODE
} finally {
    Pop-Location
}

$artifacts = Get-ChildItem -LiteralPath $buildDir -Recurse -File -Include *.elf,*.hex,*.bin,*.map -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending |
    Select-Object -First 20 FullName, Length, LastWriteTime

if ($artifacts) {
    Write-Host ""
    Write-Host "Artifacts:"
    $artifacts | Format-Table -AutoSize
}

exit $exitCode
