param(
    [string]$IdeRoot = "C:\MounRiver\MounRiver_Studio2"
)

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent $PSScriptRoot
$commonScript = Join-Path $repoRoot "scripts\MounRiverBuild.Common.ps1"
$buildScript = Join-Path $repoRoot "scripts\Invoke-MounRiverBuild.ps1"
. $commonScript

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "Assertion failed: $Message" }
}

$testRoot = Join-Path ([IO.Path]::GetTempPath()) ("mounriver-build-test-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $testRoot | Out-Null

try {
    $preferredProject = Join-Path $testRoot "preferred"
    New-Item -ItemType Directory -Path (Join-Path $preferredProject "obj") -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $preferredProject "demo.wvproj") -Value '{"toolchain":"RISC-V","component_toolchain":"${WCH:Toolchain:GCC12}"}'
    Set-Content -LiteralPath (Join-Path $preferredProject "Makefile") -Value "all:"
    Set-Content -LiteralPath (Join-Path $preferredProject "obj\makefile") -Value "all:"
    $resolved = Resolve-MounRiverMakefile -ProjectPath $preferredProject
    Assert-True ($resolved -eq (Resolve-Path -LiteralPath (Join-Path $preferredProject "obj\makefile")).Path) "obj\makefile must be preferred"

    $resourcesRoot = Join-Path $testRoot "resources"
    $gcc12 = Join-Path $resourcesRoot "components\WCH\Toolchain\RISC-V Embedded GCC12\bin"
    New-Item -ItemType Directory -Path $gcc12 -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $gcc12 "riscv-wch-elf-gcc.exe") -Value ""
    $selected = Resolve-MounRiverToolchain -ResourcesRoot $resourcesRoot -Makefile $resolved
    Assert-True ($selected.path -eq $gcc12) "GCC12 must be selected from .wvproj metadata"

    $prefixProject = Join-Path $testRoot "prefix"
    New-Item -ItemType Directory -Path $prefixProject -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $prefixProject "Makefile") -Value "CC := riscv-wch-elf-gcc"
    $gcc8 = Join-Path $resourcesRoot "components\WCH\Toolchain\RISC-V Embedded GCC\bin"
    New-Item -ItemType Directory -Path $gcc8 -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $gcc8 "riscv-none-embed-gcc.exe") -Value ""
    $prefixSelected = Resolve-MounRiverToolchain -ResourcesRoot $resourcesRoot -Makefile (Join-Path $prefixProject "Makefile")
    Assert-True ($prefixSelected.path -eq $gcc12) "riscv-wch-elf-gcc must select GCC12 when project version metadata is absent"

    $ambiguousProject = Join-Path $testRoot "ambiguous"
    New-Item -ItemType Directory -Path (Join-Path $ambiguousProject "a"), (Join-Path $ambiguousProject "b") -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $ambiguousProject "a\Makefile") -Value "all:"
    Set-Content -LiteralPath (Join-Path $ambiguousProject "b\Makefile") -Value "all:"
    $ambiguousFailed = $false
    try {
        Resolve-MounRiverMakefile -ProjectPath $ambiguousProject | Out-Null
    } catch {
        $ambiguousFailed = $_.Exception.Message -match "Multiple Makefiles found"
    }
    Assert-True $ambiguousFailed "ambiguous recursive Makefiles must require -Makefile"

    $rebuildProject = Join-Path $testRoot "rebuild"
    New-Item -ItemType Directory -Path (Join-Path $rebuildProject "obj") -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $rebuildProject "demo.wvproj") -Value '{"toolchain":"RISC-V","component_toolchain":"${WCH:Toolchain:GCC8}"}'
    $makefileLines = @(
        "all:",
        "`t@echo all>>trace.txt",
        "`t@echo current>current.bin",
        "clean:",
        "`t@echo clean>>trace.txt"
    )
    Set-Content -LiteralPath (Join-Path $rebuildProject "obj\makefile") -Value $makefileLines
    Set-Content -LiteralPath (Join-Path $rebuildProject "obj\stale.bin") -Value "stale"

    $hostExecutable = (Get-Process -Id $PID).Path
    $output = & $hostExecutable -NoProfile -ExecutionPolicy Bypass -File $buildScript -ProjectPath $rebuildProject -IdeRoot $IdeRoot -Target rebuild 2>&1
    $buildExitCode = $LASTEXITCODE
    Assert-True ($buildExitCode -eq 0) "rebuild command must succeed (exit $buildExitCode): $($output -join ' | ')"
    $trace = @(Get-Content -LiteralPath (Join-Path $rebuildProject "obj\trace.txt"))
    Assert-True ($trace.Count -eq 2 -and $trace[0] -eq "clean" -and $trace[1] -eq "all") "rebuild must run clean followed by all"
    $outputText = $output -join [Environment]::NewLine
    Assert-True ($outputText -match "current\.bin") "updated artifact must be reported"
    Assert-True ($outputText -notmatch "stale\.bin") "stale artifact must not be reported"

    $extraOutput = & $hostExecutable -NoProfile -ExecutionPolicy Bypass -File $buildScript -ProjectPath $rebuildProject -IdeRoot $IdeRoot -ExtraMakeArgs V=1 2>&1
    $extraExitCode = $LASTEXITCODE
    Assert-True ($extraExitCode -eq 0) "build with variable make arguments must succeed (exit $extraExitCode): $($extraOutput -join ' | ')"
    $traceAfterExtraArgs = @(Get-Content -LiteralPath (Join-Path $rebuildProject "obj\trace.txt"))
    Assert-True ($traceAfterExtraArgs[-1] -eq "all") "variable and option make arguments must not suppress the default all target"

    Write-Host "All MounRiver build tests passed."
} finally {
    Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
}
