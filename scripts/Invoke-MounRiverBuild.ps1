param(
    [Parameter(Position = 0)]
    [string]$ProjectPath = ".",

    [string]$IdeRoot = "C:\MounRiver\MounRiver_Studio2",

    [ValidateSet("build", "clean", "rebuild")]
    [string]$Target = "build",

    [int]$Jobs = 0,

    [string]$Makefile,

    [string]$ToolchainPath,

    [string[]]$ExtraMakeArgs = @(),

    [switch]$SkipPrerequisiteCheck,

    [switch]$VerboseOutput
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "MounRiverBuild.Common.ps1")

$resolvedProjectPath = Resolve-MounRiverExistingPath -Path $ProjectPath
$resolvedIdeRoot = Resolve-MounRiverExistingPath -Path $IdeRoot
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
        if ($ToolchainPath) {
            $preflightArgs.ToolchainPath = $ToolchainPath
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

$makefilePath = Resolve-MounRiverMakefile -ProjectPath $resolvedProjectPath -Makefile $Makefile

if (-not $makefilePath) {
    throw "No generated Makefile found under $resolvedProjectPath. Open/build the .wvproj or .mrs-workspace project in MounRiver Studio 2 first."
}

$buildDir = Split-Path -Parent $makefilePath
$toolchain = Resolve-MounRiverToolchain -ResourcesRoot $resourcesRoot -Makefile $makefilePath -ToolchainPath $ToolchainPath
if (-not $toolchain.path) {
    throw "No matching MounRiver Studio 2 toolchain found for $($toolchain.family). Pass -ToolchainPath explicitly."
}

$toolPaths = @(
    (Join-Path $resourcesRoot "others\Build_Tools\Make\bin"),
    $toolchain.path,
    (Join-Path $resourcesRoot "components\WCH\OpenOCD\OpenOCD\bin")
) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) }
$env:PATH = (($toolPaths + ($env:PATH -split [IO.Path]::PathSeparator)) | Select-Object -Unique) -join [IO.Path]::PathSeparator

$artifactBefore = @{}
Get-ChildItem -LiteralPath $buildDir -Recurse -File -Include *.elf,*.hex,*.bin,*.map -ErrorAction SilentlyContinue | ForEach-Object {
    $artifactBefore[$_.FullName] = "$($_.Length)|$($_.LastWriteTimeUtc.Ticks)"
}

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
}
$hasExplicitMakeTarget = @($ExtraMakeArgs | Where-Object {
    $_ -notmatch '^-' -and $_ -notmatch '^[A-Za-z_][A-Za-z0-9_]*[?:+!]?='
}).Count -gt 0
if ($Target -ne "clean" -and -not $hasExplicitMakeTarget) {
    $makeArgs += "all"
}
$makeArgs += $ExtraMakeArgs

if ($VerboseOutput) {
    Write-Host "IDE root: $resolvedIdeRoot"
    Write-Host "Build dir: $buildDir"
    Write-Host "make.exe: $makeExe"
    Write-Host "PATH entries:"
    $toolPaths | ForEach-Object { Write-Host "  $_" }
}
Write-Host "Command: `"$makeExe`" $($makeArgs -join ' ')"

Push-Location $buildDir
try {
    & $makeExe @makeArgs
    $exitCode = $LASTEXITCODE
} finally {
    Pop-Location
}

$artifacts = if ($exitCode -eq 0 -and $Target -ne "clean") {
    Get-ChildItem -LiteralPath $buildDir -Recurse -File -Include *.elf,*.hex,*.bin,*.map -ErrorAction SilentlyContinue |
        Where-Object {
            $currentState = "$($_.Length)|$($_.LastWriteTimeUtc.Ticks)"
            -not $artifactBefore.ContainsKey($_.FullName) -or $artifactBefore[$_.FullName] -ne $currentState
        } |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 20 FullName, Length, LastWriteTime
}

if ($artifacts) {
    Write-Host ""
    Write-Host "Artifacts:"
    $artifacts | Format-Table -AutoSize
} elseif ($exitCode -eq 0 -and $Target -ne "clean") {
    Write-Host "No new or updated firmware artifacts were detected."
}

exit $exitCode
