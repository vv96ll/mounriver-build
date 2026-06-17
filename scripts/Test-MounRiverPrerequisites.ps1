param(
    [string]$IdeRoot = "C:\MounRiver\MounRiver_Studio2",

    [string]$ProjectPath,

    [string]$Makefile,

    [ValidateSet("Auto", "Any", "RiscV", "Arm", "None")]
    [string]$RequiredToolchain = "Auto",

    [switch]$Json,

    [switch]$Quiet
)

$ErrorActionPreference = "Stop"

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

    if (-not $Root -or -not (Test-Path -LiteralPath $Root)) {
        return $null
    }

    $item = Get-Item -LiteralPath $Root
    $searchRoot = if ($item.PSIsContainer) { $item.FullName } else { $item.Directory.FullName }
    $preferred = Join-Path $searchRoot "obj\makefile"
    if (Test-Path -LiteralPath $preferred -PathType Leaf) {
        return (Resolve-Path -LiteralPath $preferred).Path
    }

    $found = Get-ChildItem -LiteralPath $searchRoot -Recurse -File -Filter "Makefile" -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($found) {
        return $found.FullName
    }

    return $null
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

$riscvCompilerPaths = @(
    (Join-Path $resourcesRoot "components\WCH\Toolchain\RISC-V Embedded GCC\bin\riscv-none-embed-gcc.exe"),
    (Join-Path $resourcesRoot "components\WCH\Toolchain\RISC-V Embedded GCC12\bin\riscv-none-embed-gcc.exe"),
    (Join-Path $resourcesRoot "components\WCH\Toolchain\RISC-V Embedded GCC15\bin\riscv-none-embed-gcc.exe"),
    (Join-Path $resourcesRoot "components\WCH\Toolchain\RISC-V Embedded GCC\bin\riscv-wch-elf-gcc.exe"),
    (Join-Path $resourcesRoot "components\WCH\Toolchain\RISC-V Embedded GCC12\bin\riscv-wch-elf-gcc.exe"),
    (Join-Path $resourcesRoot "components\WCH\Toolchain\RISC-V Embedded GCC15\bin\riscv32-wch-elf-gcc.exe")
)
$armCompilerPaths = @(
    (Join-Path $resourcesRoot "components\WCH\Toolchain\arm-none-eabi-gcc\bin\arm-none-eabi-gcc.exe")
)

$required = Resolve-RequiredToolchain -Requested $RequiredToolchain -ProjectPath $ProjectPath -Makefile $Makefile
$riscvFound = $riscvCompilerPaths | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
$armFound = $armCompilerPaths | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1

if ($required -in @("RiscV", "Any")) {
    $results.Add((New-CheckResult -Name "RISC-V GCC" -Passed ([bool]$riscvFound -or $required -eq "Any") -Message $(if ($riscvFound) { "Found" } elseif ($required -eq "Any") { "No RISC-V compiler found; ARM may still satisfy this build" } else { "Missing required RISC-V compiler" }) -Path $(if ($riscvFound) { $riscvFound } else { $riscvCompilerPaths[0] })))
}

if ($required -in @("Arm", "Any")) {
    $results.Add((New-CheckResult -Name "ARM GCC" -Passed ([bool]$armFound -or $required -eq "Any") -Message $(if ($armFound) { "Found" } elseif ($required -eq "Any") { "No ARM compiler found; RISC-V may still satisfy this build" } else { "Missing required ARM compiler" }) -Path $(if ($armFound) { $armFound } else { $armCompilerPaths[0] })))
}

if ($required -eq "Any" -and -not ($riscvFound -or $armFound)) {
    $results.Add((New-CheckResult -Name "Any WCH GCC" -Passed $false -Message "Missing both RISC-V and ARM compilers" -Path $resourcesRoot))
}

$openOcdPath = Join-Path $resourcesRoot "components\WCH\OpenOCD\OpenOCD\bin\openocd.exe"
$results.Add((Test-Executable -Name "OpenOCD" -Path $openOcdPath -Required $false))

if ($ProjectPath) {
    if (Test-Path -LiteralPath $ProjectPath) {
        $resolvedProject = (Resolve-Path -LiteralPath $ProjectPath).Path
        $results.Add((New-CheckResult -Name "Project path" -Passed $true -Message "Found" -Path $resolvedProject))
        $detectedMakefile = if ($Makefile) { $Makefile } else { Find-ProjectMakefile -Root $resolvedProject }
        $results.Add((New-CheckResult -Name "Project Makefile" -Passed ([bool]$detectedMakefile -and (Test-Path -LiteralPath $detectedMakefile -PathType Leaf)) -Message $(if ($detectedMakefile -and (Test-Path -LiteralPath $detectedMakefile -PathType Leaf)) { "Found" } else { "No generated Makefile found; open/build/export the project in MounRiver Studio 2 first" }) -Path $(if ($detectedMakefile) { $detectedMakefile } else { $resolvedProject })))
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
