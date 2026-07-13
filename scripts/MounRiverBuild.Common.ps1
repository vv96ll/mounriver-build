Set-StrictMode -Version Latest

function Resolve-MounRiverExistingPath {
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [string]$BasePath
    )

    $candidates = if ([IO.Path]::IsPathRooted($Path)) {
        @($Path)
    } else {
        @($Path)
        if ($BasePath) { $candidates += (Join-Path $BasePath $Path) }
    }

    foreach ($candidate in $candidates | Select-Object -Unique) {
        if (Test-Path -LiteralPath $candidate) {
            return (Resolve-Path -LiteralPath $candidate).Path
        }
    }

    throw "Path not found: $Path"
}

function Get-MounRiverStartDirectory {
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $item = Get-Item -LiteralPath $Path
    if ($item.PSIsContainer) { return $item.FullName }
    return $item.Directory.FullName
}

function Resolve-MounRiverMakefile {
    param(
        [Parameter(Mandatory)]
        [string]$ProjectPath,

        [string]$Makefile
    )

    $resolvedProject = Resolve-MounRiverExistingPath -Path $ProjectPath
    $startDirectory = Get-MounRiverStartDirectory -Path $resolvedProject

    if ($Makefile) {
        $resolvedMakefile = Resolve-MounRiverExistingPath -Path $Makefile -BasePath $startDirectory
        if (-not (Test-Path -LiteralPath $resolvedMakefile -PathType Leaf)) {
            throw "Makefile is not a file: $resolvedMakefile"
        }
        return $resolvedMakefile
    }

    $projectItem = Get-Item -LiteralPath $resolvedProject
    if (-not $projectItem.PSIsContainer -and $projectItem.Name -ieq "makefile") {
        return $projectItem.FullName
    }

    $directory = $startDirectory
    $searchRoot = $startDirectory
    while ($directory) {
        $objMakefile = Join-Path $directory "obj\makefile"
        if (Test-Path -LiteralPath $objMakefile -PathType Leaf) {
            return (Resolve-Path -LiteralPath $objMakefile).Path
        }

        $rootMakefile = Join-Path $directory "Makefile"
        if (Test-Path -LiteralPath $rootMakefile -PathType Leaf) {
            return (Resolve-Path -LiteralPath $rootMakefile).Path
        }

        $hasProjectMarker = @(Get-ChildItem -LiteralPath $directory -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -ieq ".wvproj" -or $_.Extension -ieq ".mrs-workspace" }).Count -gt 0
        if ($hasProjectMarker) {
            $searchRoot = $directory
            break
        }

        $parent = Split-Path -Parent $directory
        if (-not $parent -or $parent -eq $directory) { break }
        $directory = $parent
    }

    $candidates = @(Get-ChildItem -LiteralPath $searchRoot -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ieq "makefile" } |
        Sort-Object FullName)

    if ($candidates.Count -eq 1) {
        return $candidates[0].FullName
    }
    if ($candidates.Count -gt 1) {
        $candidateList = ($candidates.FullName | ForEach-Object { "  $_" }) -join [Environment]::NewLine
        throw "Multiple Makefiles found. Pass -Makefile explicitly:$([Environment]::NewLine)$candidateList"
    }

    return $null
}

function Find-MounRiverProjectFile {
    param(
        [Parameter(Mandatory)]
        [string]$StartDirectory
    )

    $directory = $StartDirectory
    while ($directory) {
        $projects = @(Get-ChildItem -LiteralPath $directory -File -Filter "*.wvproj" -ErrorAction SilentlyContinue |
            Sort-Object FullName)
        if ($projects.Count -eq 1) { return $projects[0].FullName }
        if ($projects.Count -gt 1) { return $null }

        $parent = Split-Path -Parent $directory
        if (-not $parent -or $parent -eq $directory) { break }
        $directory = $parent
    }
    return $null
}

function Resolve-MounRiverToolchain {
    param(
        [Parameter(Mandatory)]
        [string]$ResourcesRoot,

        [Parameter(Mandatory)]
        [string]$Makefile,

        [string]$ToolchainPath
    )

    if ($ToolchainPath) {
        $resolved = Resolve-MounRiverExistingPath -Path $ToolchainPath
        if (-not (Test-Path -LiteralPath $resolved -PathType Container)) {
            throw "Toolchain path is not a directory: $resolved"
        }
        $makeText = Get-Content -LiteralPath $Makefile -Raw -ErrorAction SilentlyContinue
        $expectedCompiler = if ($makeText -match "arm-none-eabi-gcc") {
            "arm-none-eabi-gcc.exe"
        } elseif ($makeText -match "riscv32-wch-elf-gcc") {
            "riscv32-wch-elf-gcc.exe"
        } elseif ($makeText -match "riscv-wch-elf-gcc") {
            "riscv-wch-elf-gcc.exe"
        } elseif ($makeText -match "riscv-none-embed-gcc") {
            "riscv-none-embed-gcc.exe"
        } else {
            $null
        }
        $compiler = if ($expectedCompiler) {
            $candidate = Join-Path $resolved $expectedCompiler
            if (Test-Path -LiteralPath $candidate -PathType Leaf) { $candidate } else { $null }
        } else {
            Get-ChildItem -LiteralPath $resolved -File -Filter "*gcc.exe" -ErrorAction SilentlyContinue |
                Select-Object -First 1 -ExpandProperty FullName
        }
        if (-not $compiler) {
            throw "No matching GCC executable found in explicit toolchain path: $resolved"
        }
        return [pscustomobject]@{ family = "Explicit"; label = "Explicit"; path = $resolved; compilerPath = $compiler }
    }

    $makeText = Get-Content -LiteralPath $Makefile -Raw -ErrorAction SilentlyContinue
    $buildDirectory = Split-Path -Parent $Makefile
    $projectFile = Find-MounRiverProjectFile -StartDirectory $buildDirectory
    $projectText = if ($projectFile) { Get-Content -LiteralPath $projectFile -Raw -ErrorAction SilentlyContinue } else { "" }

    $family = if ($makeText -match "arm-none-eabi" -or $projectText -match '"toolchain"\s*:\s*"ARM') {
        "Arm"
    } elseif ($makeText -match "riscv|risc-v|wch-elf" -or $projectText -match '"toolchain"\s*:\s*"RISC-V') {
        "RiscV"
    } else {
        "Unknown"
    }

    $compilerNames = @(if ($family -eq "Arm") {
        "arm-none-eabi-gcc.exe"
    } elseif ($makeText -match "riscv32-wch-elf-gcc") {
        "riscv32-wch-elf-gcc.exe"
    } elseif ($makeText -match "riscv-wch-elf-gcc") {
        "riscv-wch-elf-gcc.exe"
    } elseif ($makeText -match "riscv-none-embed-gcc") {
        "riscv-none-embed-gcc.exe"
    })

    $relativePaths = if ($family -eq "Arm") {
        @("components\WCH\Toolchain\arm-none-eabi-gcc\bin")
    } elseif ($projectText -match '\$\{WCH:Toolchain:GCC15\}') {
        @("components\WCH\Toolchain\RISC-V Embedded GCC15\bin")
    } elseif ($projectText -match '\$\{WCH:Toolchain:GCC12\}') {
        @("components\WCH\Toolchain\RISC-V Embedded GCC12\bin")
    } elseif ($projectText -match '\$\{WCH:Toolchain:GCC8\}') {
        @("components\WCH\Toolchain\RISC-V Embedded GCC\bin")
    } elseif ($makeText -match "riscv32-wch-elf-gcc") {
        @(
            "components\WCH\Toolchain\RISC-V Embedded GCC15\bin",
            "components\WCH\Toolchain\RISC-V Embedded GCC12\bin",
            "components\WCH\Toolchain\RISC-V Embedded GCC\bin"
        )
    } elseif ($makeText -match "riscv-wch-elf-gcc") {
        @(
            "components\WCH\Toolchain\RISC-V Embedded GCC12\bin",
            "components\WCH\Toolchain\RISC-V Embedded GCC\bin",
            "components\WCH\Toolchain\RISC-V Embedded GCC15\bin"
        )
    } elseif ($family -eq "RiscV") {
        @(
            "components\WCH\Toolchain\RISC-V Embedded GCC\bin",
            "components\WCH\Toolchain\RISC-V Embedded GCC12\bin",
            "components\WCH\Toolchain\RISC-V Embedded GCC15\bin"
        )
    } else {
        @(
            "components\WCH\Toolchain\RISC-V Embedded GCC\bin",
            "components\WCH\Toolchain\RISC-V Embedded GCC12\bin",
            "components\WCH\Toolchain\RISC-V Embedded GCC15\bin",
            "components\WCH\Toolchain\arm-none-eabi-gcc\bin"
        )
    }

    foreach ($relativePath in $relativePaths) {
        $candidate = Join-Path $ResourcesRoot $relativePath
        if (Test-Path -LiteralPath $candidate -PathType Container) {
            $compiler = if ($compilerNames.Count -gt 0) {
                $compilerNames | ForEach-Object { Join-Path $candidate $_ } |
                    Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
                    Select-Object -First 1
            } else {
                Get-ChildItem -LiteralPath $candidate -File -Filter "*gcc.exe" -ErrorAction SilentlyContinue |
                    Select-Object -First 1 -ExpandProperty FullName
            }
            if (-not $compiler) { continue }
            $label = Split-Path -Leaf (Split-Path -Parent $candidate)
            return [pscustomobject]@{ family = $family; label = $label; path = $candidate; compilerPath = $compiler }
        }
    }

    return [pscustomobject]@{ family = $family; label = "Not found"; path = $null; compilerPath = $null }
}
