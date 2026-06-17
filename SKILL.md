---
name: mounriver-build
description: Build and diagnose MounRiver Studio 2 embedded firmware projects from Codex on Windows. Use when working with WCH MounRiver Studio projects, .wvproj files, MounRiver .mrs-workspace workspaces, generated Makefiles, CH32/CH57x/CH58x/CH59x projects, RISC-V or ARM GCC toolchains bundled with MounRiver Studio, or requests to build, clean, rebuild, locate artifacts, inspect compile errors, or configure the command-line environment for MounRiver Studio 2.
---

# MounRiver Build

## Quick Start

Use the bundled script first when the user asks to build a MounRiver project:

```powershell
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Invoke-MounRiverBuild.ps1" -ProjectPath "C:\path\to\project"
```

Run the prerequisite check directly when preparing a machine, debugging environment setup, or validating the skill before publishing:

```powershell
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Test-MounRiverPrerequisites.ps1" -IdeRoot "C:\MounRiver\MounRiver_Studio2" -ProjectPath "C:\path\to\project"
```

Default IDE root:

```text
C:\MounRiver\MounRiver_Studio2
```

The build script runs the prerequisite check, prepends MounRiver Studio 2 build tools to `PATH`, locates a `Makefile`, runs MounRiver's bundled `make.exe`, and reports common output artifacts.

## Workflow

1. Locate the project root. Prefer a folder containing `Makefile`, `.wvproj`, `.mrs-workspace`, or `CMakeLists.txt`.
2. Run `scripts/Test-MounRiverPrerequisites.ps1` when setting up a new machine, publishing/checking the skill, or diagnosing missing tools.
3. If a `Makefile` exists, run `scripts/Invoke-MounRiverBuild.ps1` with the root or any child path. The build script also runs the prerequisite check automatically unless `-SkipPrerequisiteCheck` is passed.
4. If the user asks for clean or rebuild, pass `-Target clean` or `-Target rebuild`.
5. If no `Makefile` exists but `.wvproj` or `.mrs-workspace` does, explain that MounRiver must generate/export the build files first. Open with:

```powershell
& "C:\MounRiver\MounRiver_Studio2\bin\mounriver-studio 2.cmd" "C:\path\to\project"
```

6. After a build, inspect the compiler output before editing code. Treat missing include paths, linker script errors, and undefined references as project configuration problems unless source changes clearly caused them.
7. Report the actual command, exit code, and artifact paths (`.elf`, `.hex`, `.bin`, `.map`) to the user.

## Useful Paths

MounRiver Studio 2 tools are installed below:

```text
C:\MounRiver\MounRiver_Studio2\resources\app\resources\win32
```

Important subpaths:

```text
others\Build_Tools\Make\bin
components\WCH\Toolchain\RISC-V Embedded GCC\bin
components\WCH\Toolchain\RISC-V Embedded GCC12\bin
components\WCH\Toolchain\RISC-V Embedded GCC15\bin
components\WCH\Toolchain\arm-none-eabi-gcc\bin
components\WCH\OpenOCD\OpenOCD\bin
```

Use the exact MounRiver `make.exe` path instead of assuming GNU Make exists in the system PATH.

## Build Script Options

Examples:

```powershell
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Invoke-MounRiverBuild.ps1" -ProjectPath . -Jobs 8
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Invoke-MounRiverBuild.ps1" -ProjectPath . -Target clean
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Invoke-MounRiverBuild.ps1" -ProjectPath . -Target rebuild -VerboseOutput
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Test-MounRiverPrerequisites.ps1" -ProjectPath . -Json
```

Parameters:

- `-ProjectPath`: file or directory inside the MounRiver project.
- `-IdeRoot`: override when MounRiver Studio is not installed at `C:\MounRiver\MounRiver_Studio2`.
- `-Target`: `build`, `clean`, or `rebuild`. `rebuild` runs `clean` then default make.
- `-Jobs`: passed to `make -j`.
- `-Makefile`: explicit Makefile path when multiple build folders exist.
- `-ExtraMakeArgs`: additional arguments passed through to make.
- `-SkipPrerequisiteCheck`: bypass the automatic environment check when needed.
- `-VerboseOutput`: print resolved tool paths before building.

## Failure Handling

If prerequisite checks fail, run `scripts/Test-MounRiverPrerequisites.ps1` without `-Quiet` and fix the first missing required item. It checks Windows, the IDE root, `resources\app\resources\win32`, MounRiver `make.exe`, WCH RISC-V or ARM GCC, optional OpenOCD, the project path, and a generated Makefile.

If `make.exe` is missing, verify `C:\MounRiver\MounRiver_Studio2` exists and rerun with `-IdeRoot`.

If no `Makefile` is found:

- Search for `.wvproj` and `.mrs-workspace`.
- Ask the user whether the project has been built/exported from MounRiver Studio before.
- Do not invent a Makefile from `.wvproj` unless the user explicitly asks for a manual port.

If `riscv-none-embed-gcc`, `riscv-wch-elf-gcc`, `riscv32-wch-elf-gcc`, or `arm-none-eabi-gcc` is not found, run with `-VerboseOutput` and confirm the expected toolchain directory exists.

If the compiler emits mojibake, rerun in PowerShell with UTF-8 output:

```powershell
$OutputEncoding = [Console]::OutputEncoding = [Text.UTF8Encoding]::new()
```

If paths contain spaces, use PowerShell array arguments or quoted strings. Avoid building command strings for `Invoke-Expression`.
