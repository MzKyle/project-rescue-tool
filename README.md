# Project Rescue Tool

PowerShell rescue toolkit for authorized project migration and verification.

It can:

- scan folders for `E-SafeNet ... LOCK` file headers
- inspect a project and report recoverable, skipped, and locked files
- dry-run a rescue export without writing transport files
- export Git repositories or ordinary project folders into a verified transport tree
- validate a transport folder before restore
- run an inspect/export/validate flow with `rescue all`
- rebuild a clean project tree from Git object data
- create a verified Git bundle for a clean machine
- export files with transport suffixes and restore original names from a manifest

It does not decrypt locked files, stop protection software, disable security controls, bypass access controls, or copy locked-file evidence. It restores from trusted readable sources such as Git objects, clean worktree files, ordinary readable directories, backups, or an existing rescue transport folder. If a source file is already only a lock/encrypted payload and no clean copy exists, the tool records metadata only and marks it as unrecoverable.

For an English-first bilingual user guide with Chinese notes, see [README.bilingual.md](README.bilingual.md).

See [REPORT.md](REPORT.md) for the technical comparison between the failed `.txt` exporter and this rescue toolkit.

## Commands

Run from this folder:

```powershell
.\rescue.cmd help
```

Scan a folder:

```powershell
.\rescue.cmd scan -Source C:\Users\Sany\robot_data_uploader
```

Inspect a project and get a recovery report:

```powershell
.\rescue.cmd inspect -Source C:\Users\Sany\robot_data_uploader
```

Preview an export without creating transport files:

```powershell
.\rescue.cmd dry-run -Source C:\Users\Sany\robot_data_uploader -Destination D:\sany\robot_data_uploader_transport
```

Export any supported project into a `.rescue` transport folder:

```powershell
.\rescue.cmd export -Source C:\Users\Sany\robot_data_uploader -Destination D:\sany\robot_data_uploader_transport -Force
```

Validate a transport folder before restore:

```powershell
.\rescue.cmd validate -Source D:\sany\robot_data_uploader_transport
```

Run the recommended one-step rescue flow:

```powershell
.\rescue.cmd rescue all -Source C:\Users\Sany\robot_data_uploader -Destination D:\sany\robot_data_uploader_transport -Force
```

Restore from a generic transport folder:

```powershell
.\rescue.cmd restore -Source D:\sany\robot_data_uploader_transport -Destination D:\sany\robot_data_uploader_restored -Force
```

Run the built-in smoke test after copying the tool to a new machine:

```powershell
.\rescue.cmd self-test
```

Create a Git bundle:

```powershell
.\rescue.cmd bundle -Repo C:\Users\Sany\robot_data_uploader -Bundle D:\sany\robot_data_uploader.bundle -Force
```

Recover exact project filenames from Git objects:

```powershell
.\rescue.cmd recover -Repo C:\Users\Sany\robot_data_uploader -Destination D:\sany\robot_data_uploader_recovered -Force
```

Export with changed transport suffixes:

```powershell
.\rescue.cmd suffix-export -Repo C:\Users\Sany\robot_data_uploader -Destination D:\sany\robot_data_uploader_transport -SuffixMode Encode -TransportExtension .rescue -Force
```

Restore original filenames from a suffix transport folder:

```powershell
.\rescue.cmd suffix-restore -Source D:\sany\robot_data_uploader_transport -Destination D:\sany\robot_data_uploader_restored -Force
```

PowerShell 7 works with the same commands:

```powershell
pwsh ./rescue.ps1 inspect -Source /path/to/project
pwsh ./rescue.ps1 dry-run -Source /path/to/project
pwsh ./rescue.ps1 export -Source /path/to/project -Destination /path/to/project_transport -Force
pwsh ./rescue.ps1 validate -Source /path/to/project_transport
pwsh ./rescue.ps1 rescue all -Source /path/to/project -Destination /path/to/project_transport -Force
pwsh ./rescue.ps1 restore -Source /path/to/project_transport -Destination /path/to/project_restored -Force
pwsh ./rescue.ps1 self-test
```

## Project Layout

- `rescue.cmd` and `rescue.ps1`: command-line entrypoints.
- `src/ProjectRescue.psm1`: lightweight module loader.
- `src/internal/*.ps1`: implementation split by core helpers, source collection, transport, and public commands.
- `tests/smoke.ps1`: dependency-free smoke test used by `self-test`.
- `scripts/package.ps1`: creates a portable ZIP and SHA-256 file.
- `RELEASE.md`: copy-and-verify checklist for moving the tool to another machine.

## Generic Export Behavior

`export` uses `-SourceType Auto` by default:

- Git repositories export committed `HEAD` files first, then replace or add readable, unlocked modified/untracked worktree files.
- Ordinary directories export readable source files while pruning common generated folders such as `node_modules`, `dist`, `build`, `__pycache__`, `target`, `bin`, `obj`, `vendor`, and `out`; simple root `.gitignore` exclude rules are also honored.
- Locked source files are skipped and recorded in `project-rescue-export-report.json` and `project-rescue-manifest.json`.
- Generic transports use manifest format `project-rescue-transport/v2`.
- Reports use recovery conclusions: `recoverable`, `needs-clean-machine-restore`, and `unrecoverable-without-clean-copy`.

Optional `rescue.config.json` in the source root can refine collection:

```json
{
  "include": ["src/**", "README.md", "package.json"],
  "exclude": ["secrets/**", "*.tmp"],
  "transportExtension": ".rescue",
  "suffixMode": "Encode"
}
```

## Portable Release

Create a portable ZIP:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\package.ps1
```

The package excludes generated rescue outputs in `out/` and writes a SHA-256 file next to the ZIP.

## Suffix Modes

- `Encode`: safest default. Example: `main.py` -> `main.__ext_py.rescue`
- `Append`: preserves the full name. Example: `main.py` -> `main.py.rescue`
- `Replace`: replaces the final extension. Example: `main.py` -> `main.rescue`

Every suffix export writes `project-rescue-manifest.json`, which records the original path, transport path, Git object id, size, and SHA-256.

## Current Machine Observation

On this machine, `suffix-export` with `Encode` mode produced a clean transport folder for all 74 files from `robot_data_uploader`.

Restoring original filenames on this same machine caused these files to be locked again:

```text
pre_upload_logic_code/clean.py
pre_upload_logic_code/data_collect_node.py
pre_upload_logic_code/main.py
pre_upload_logic_code/split.py
```

So the practical workflow is:

1. Create `bundle` or `suffix-export` transport here.
2. Move the output to a clean authorized machine.
3. Run `git clone <bundle>` or `suffix-restore` there.
