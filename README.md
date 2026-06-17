# MounRiver Build Skill

Codex skill for building and diagnosing WCH MounRiver Studio 2 firmware projects on Windows.

Use this skill when working with MounRiver Studio 2 projects that contain `.wvproj`, `.mrs-workspace`, generated Makefiles, CH32/CH57x/CH58x/CH59x firmware, or WCH RISC-V / ARM GCC toolchains.

## Contents

```text
mounriver-build/
├── SKILL.md
├── agents/
│   └── openai.yaml
└── scripts/
    ├── Invoke-MounRiverBuild.ps1
    └── Test-MounRiverPrerequisites.ps1
```

## Install

Clone or copy this repository into your Codex skills directory:

```powershell
git clone https://github.com/vv96ll/mounriver-build.git "$env:USERPROFILE\.codex\skills\mounriver-build"
```

Restart Codex after installing the skill.

## Requirements

- Windows
- MounRiver Studio 2 installed
- Default IDE path: `C:\MounRiver\MounRiver_Studio2`
- Generated MounRiver build files, usually an `obj\makefile`

The scripts use MounRiver's bundled tools instead of assuming `make` or GCC are available on `PATH`.

## Check Prerequisites

Run the preflight check before building or when setting up a new machine:

```powershell
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Test-MounRiverPrerequisites.ps1" -ProjectPath "C:\path\to\project"
```

If MounRiver Studio 2 is installed elsewhere:

```powershell
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Test-MounRiverPrerequisites.ps1" -IdeRoot "D:\Tools\MounRiver_Studio2" -ProjectPath "C:\path\to\project"
```

JSON output is available for automation:

```powershell
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Test-MounRiverPrerequisites.ps1" -ProjectPath "C:\path\to\project" -Json
```

The check verifies:

- Windows runtime
- MounRiver Studio 2 root directory
- `resources\app\resources\win32`
- MounRiver `make.exe`
- WCH RISC-V GCC or ARM GCC
- OpenOCD, when present
- project path
- generated Makefile, including the common `obj\makefile` location

## Build

Build a project:

```powershell
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Invoke-MounRiverBuild.ps1" -ProjectPath "C:\path\to\project"
```

Specify a generated Makefile explicitly:

```powershell
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Invoke-MounRiverBuild.ps1" -ProjectPath "C:\path\to\project" -Makefile "C:\path\to\project\obj\makefile"
```

Clean or rebuild:

```powershell
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Invoke-MounRiverBuild.ps1" -ProjectPath "C:\path\to\project" -Target clean
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Invoke-MounRiverBuild.ps1" -ProjectPath "C:\path\to\project" -Target rebuild
```

Use parallel jobs:

```powershell
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Invoke-MounRiverBuild.ps1" -ProjectPath "C:\path\to\project" -Jobs 8
```

The build script automatically runs the prerequisite check first. Use `-SkipPrerequisiteCheck` only when you intentionally want to bypass it.

## Common Failure Cases

If no Makefile is found, open or build the project in MounRiver Studio 2 first so it generates build files.

If `make.exe` is missing, verify the IDE root or pass `-IdeRoot`.

If GCC is missing, run the prerequisite check without `-Quiet` and confirm the expected WCH toolchain directory exists under `resources\app\resources\win32`.

If a generated Makefile reports only one object as up to date, pass the aggregate target explicitly:

```powershell
& "$env:USERPROFILE\.codex\skills\mounriver-build\scripts\Invoke-MounRiverBuild.ps1" -ProjectPath "C:\path\to\project" -ExtraMakeArgs all
```
