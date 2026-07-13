param(
    [string]$IdeRoot = "C:\MounRiver\MounRiver_Studio2",

    [string]$ProjectPath,

    [string]$Makefile,

    [string]$ToolchainPath,

    [ValidateSet("Auto", "Any", "RiscV", "Arm", "None")]
    [string]$RequiredToolchain = "Auto",

    [switch]$Json,

    [switch]$Quiet
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "MounRiverBuild.Common.ps1")

function New-CheckResult {
    param(
        [string]$Name,
        [bool]$Passed,
        [string]$Message,
        [string]$Path = ""
    )

    [pscustomobject]@{
        name = $Name
        passed = $Passed
        message = $Message
        path = $Path
    }
}

function Test-Executable {
    param(
        [string]$Name,
        [string]$Path,
        [bool]$Required = $true
    )

    if (Test-Path -LiteralPath $Path -PathType Leaf) {
        return New-CheckResult -Name $Name -Passed $true -Message "Found" -Path $Path
    }

    $message = if ($Required) { "Missing required executable" } else { "Optional executable not found" }
    return New-CheckResult -Name $Name -Passed (-not $Required) -Message $message -Path $Path
}

function Test-Directory {
    param(
        [string]$Name,
        [string]$Path,
        [bool]$Required = $true
    )

    if (Test-Path -LiteralPath $Path -PathType Container) {
        return New-CheckResult -Name $Name -Passed $true -Message "Found" -Path $Path
    }

    $message = if ($Required) { "Missing required directory" } else { "Optional directory not found" }
    return New-CheckResult -Name $Name -Passed (-not $Required) -Message $message -Path $Path
}

function Find-ProjectMakefile {
    param([string]$Root)

    try {
        return Resolve-MounRiverMakefile -ProjectPath $Root -Makefile $Makefile
    } catch {
        return $null
    }
}

function Resolve-RequiredToolchain {
    param(
        [string]$Requested,
        [string]$ProjectPath,
        [string]$Makefile
    )

    if ($Requested -ne "Auto") {
        return $Requested
    }

    $filesToInspect = @()
    if ($Makefile -and (Test-Path -LiteralPath $Makefile -PathType Leaf)) {
        $filesToInspect += $Makefile
    } elseif ($ProjectPath) {
        $detectedMakefile = Find-ProjectMakefile -Root $ProjectPath
        if ($detectedMakefile) {
            $filesToInspect += $detectedMakefile
        }
    }

    foreach ($file in $filesToInspect) {
        $text = Get-Content -LiteralPath $file -Raw -ErrorAction SilentlyContinue
        if ($text -match "arm-none-eabi") { return "Arm" }
        if ($text -match "riscv|risc-v|wch-elf") { return "RiscV" }
    }

    return "Any"
}

$results = New-Object System.Collections.Generic.List[object]
$runningOnWindows = $PSVersionTable.Platform -eq "Win32NT" -or [System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)
$results.Add((New-CheckResult -Name "Windows" -Passed $runningOnWindows -Message $(if ($runningOnWindows) { "Running on Windows" } else { "MounRiver Studio 2 builds are expected to run on Windows" })))

$resolvedIdeRoot = $null
if (Test-Path -LiteralPath $IdeRoot -PathType Container) {
    $resolvedIdeRoot = (Resolve-Path -LiteralPath $IdeRoot).Path
}

$results.Add((Test-Directory -Name "MounRiver Studio 2 root" -Path $IdeRoot))

$resourcesRoot = if ($resolvedIdeRoot) { Join-Path $resolvedIdeRoot "resources\app\resources\win32" } else { Join-Path $IdeRoot "resources\app\resources\win32" }
$results.Add((Test-Directory -Name "MounRiver win32 resources" -Path $resourcesRoot))
$results.Add((Test-Executable -Name "MounRiver IDE launcher" -Path (Join-Path $IdeRoot "bin\mounriver-studio 2.cmd") -Required $false))
$results.Add((Test-Executable -Name "MounRiver make.exe" -Path (Join-Path $resourcesRoot "others\Build_Tools\Make\bin\make.exe")))

$required = Resolve-RequiredToolchain -Requested $RequiredToolchain -ProjectPath $ProjectPath -Makefile $Makefile
$detectedMakefile = if ($ProjectPath) { Find-ProjectMakefile -Root $ProjectPath } else { $null }
if ($required -ne "None" -and $detectedMakefile) {
    try {
        $toolchain = Resolve-MounRiverToolchain -ResourcesRoot $resourcesRoot -Makefile $detectedMakefile -ToolchainPath $ToolchainPath
        $compiler = if ($toolchain.path) {
            Get-ChildItem -LiteralPath $toolchain.path -File -Filter "*gcc.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
        } else {
            $null
        }
        $familyMatches = $required -in @("Any", $toolchain.family) -or $toolchain.family -eq "Explicit"
        $passed = [bool]$compiler -and $familyMatches
        $message = if (-not $familyMatches) { "Selected toolchain does not match required family $required" } elseif ($compiler) { "Found $($toolchain.label)" } else { "No GCC executable found in selected toolchain" }
        $results.Add((New-CheckResult -Name "Selected WCH GCC" -Passed $passed -Message $message -Path $(if ($compiler) { $compiler.FullName } elseif ($toolchain.path) { $toolchain.path } else { $resourcesRoot })))
    } catch {
        $results.Add((New-CheckResult -Name "Selected WCH GCC" -Passed $false -Message $_.Exception.Message -Path $resourcesRoot))
    }
} elseif ($required -ne "None") {
    $fallbackPaths = @(
        (Join-Path $resourcesRoot "components\WCH\Toolchain\RISC-V Embedded GCC\bin"),
        (Join-Path $resourcesRoot "components\WCH\Toolchain\RISC-V Embedded GCC12\bin"),
        (Join-Path $resourcesRoot "components\WCH\Toolchain\RISC-V Embedded GCC15\bin"),
        (Join-Path $resourcesRoot "components\WCH\Toolchain\arm-none-eabi-gcc\bin")
    )
    $fallbackCompiler = $fallbackPaths | Where-Object { Test-Path -LiteralPath $_ -PathType Container } | ForEach-Object {
        Get-ChildItem -LiteralPath $_ -File -Filter "*gcc.exe" -ErrorAction SilentlyContinue
    } | Select-Object -First 1
    $results.Add((New-CheckResult -Name "Any WCH GCC" -Passed ([bool]$fallbackCompiler) -Message $(if ($fallbackCompiler) { "Found" } else { "No WCH GCC executable found" }) -Path $(if ($fallbackCompiler) { $fallbackCompiler.FullName } else { $resourcesRoot })))
}

$openOcdPath = Join-Path $resourcesRoot "components\WCH\OpenOCD\OpenOCD\bin\openocd.exe"
$results.Add((Test-Executable -Name "OpenOCD" -Path $openOcdPath -Required $false))

if ($ProjectPath) {
    if (Test-Path -LiteralPath $ProjectPath) {
        $resolvedProject = (Resolve-Path -LiteralPath $ProjectPath).Path
        $results.Add((New-CheckResult -Name "Project path" -Passed $true -Message "Found" -Path $resolvedProject))
        try {
            $projectMakefile = Resolve-MounRiverMakefile -ProjectPath $resolvedProject -Makefile $Makefile
            $results.Add((New-CheckResult -Name "Project Makefile" -Passed ([bool]$projectMakefile) -Message $(if ($projectMakefile) { "Found" } else { "No generated Makefile found; open/build the project in MounRiver Studio 2 first" }) -Path $(if ($projectMakefile) { $projectMakefile } else { $resolvedProject })))
        } catch {
            $results.Add((New-CheckResult -Name "Project Makefile" -Passed $false -Message $_.Exception.Message -Path $resolvedProject))
        }
    } else {
        $results.Add((New-CheckResult -Name "Project path" -Passed $false -Message "Path not found" -Path $ProjectPath))
    }
}

$failed = @($results | Where-Object { -not $_.passed })

if ($Json) {
    $summary = [ordered]@{
        passed = ($failed.Count -eq 0)
        requiredToolchain = $required
        ideRoot = $IdeRoot
        results = $results.ToArray()
    }
    $summary | ConvertTo-Json -Depth 5
} elseif (-not $Quiet) {
    $results | Format-Table -AutoSize name, passed, message, path
    if ($failed.Count -eq 0) {
        Write-Host "Prerequisite check passed."
    } else {
        Write-Host "Prerequisite check failed: $($failed.Count) issue(s)." -ForegroundColor Red
    }
}

if ($failed.Count -gt 0) {
    exit 1
}

exit 0
