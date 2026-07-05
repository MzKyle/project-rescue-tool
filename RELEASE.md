# Project Rescue Tool Release Notes

## Files to Copy

Copy these items together when moving the tool to another authorized machine:

```text
rescue.cmd
rescue.ps1
src/
tests/
scripts/
README.md
RELEASE.md
VERSION
```

The `out/` folder is not required for the tool itself. It contains generated rescue outputs and can be copied only when you intentionally want to move those outputs.

## Build a Portable ZIP

From the project folder, run:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\package.ps1
```

The script writes `dist/project-rescue-tool-vX.Y.Z.zip` and a matching `.sha256` file. The ZIP contains only the tool files, not generated rescue outputs.

## Verify After Copy

From the copied folder, run:

```powershell
.\rescue.cmd self-test
```

or with PowerShell 7:

```powershell
pwsh ./rescue.ps1 self-test
```

The self-test creates temporary Git and directory projects, exports them, restores them, checks lock-file skip behavior, validates `rescue.config.json`, and verifies legacy v1 transport compatibility.

For the normal multi-user workflow, run:

```powershell
.\rescue.cmd rescue all -Source <project> -Destination <transport-dir> -Force
.\rescue.cmd validate -Source <transport-dir>
```

Restore original filenames only on a clean authorized machine:

```powershell
.\rescue.cmd restore -Source <transport-dir> -Destination <restored-project> -Force
```

## Expected Runtime Dependencies

- Windows PowerShell 5.1 or PowerShell 7.
- Git on `PATH` for Git repository export, bundle, and the self-test Git scenario.
- No Pester or third-party PowerShell module is required.

## Operational Boundary

This tool does not decrypt locked files, bypass security controls, or copy locked-file evidence. It restores from trusted readable sources and records only metadata for locked/unrecoverable files in reports.
