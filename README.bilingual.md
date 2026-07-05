# Project Rescue Tool User Guide

Project Rescue Tool is a portable recovery helper for authorized project owners and maintainers. It collects recoverable source files from trusted sources such as Git repositories, clean directories, backups, and existing rescue transport folders.

Project Rescue Tool 是一个面向授权项目所有者和维护者的便携恢复工具。它用于从 Git 仓库、干净目录、备份和已有运输目录等可信来源中收集可恢复源码。

The tool does not decrypt, crack, bypass, or disable encryption or security controls. Locked files are not copied as evidence packages. Reports record only metadata such as path, size, SHA-256, status, reason, and timestamps.

本工具不做解密、破解、绕过或禁用任何加密与安全机制。已锁文件不会被复制成证据包。报告只记录路径、大小、SHA-256、状态、原因和时间等元数据。

## Quick Start

Run commands from the tool directory:

从工具目录运行命令：

```powershell
cd D:\sany\project-rescue-tool
```

Check that the portable tool works:

先确认便携工具自身可用：

```powershell
.\rescue.cmd self-test
```

Preview what would be collected without writing transport files:

只预览将会收集哪些文件，不写入运输文件：

```powershell
.\rescue.cmd dry-run -Source D:\path\to\project -Destination D:\path\to\transport
```

Run the recommended multi-user recovery flow:

执行推荐的多用户恢复流程：

```powershell
.\rescue.cmd rescue all -Source D:\path\to\project -Destination D:\path\to\transport -Force
```

Validate a transport folder:

校验运输目录：

```powershell
.\rescue.cmd validate -Source D:\path\to\transport
```

Restore only on a clean, trusted machine or environment:

只在干净、可信的机器或环境中还原：

```powershell
.\rescue.cmd restore -Source D:\path\to\transport -Destination D:\path\to\restored-project -Force
```

## Recommended Workflow

1. Run `self-test` after copying the tool to a machine.
2. Run `dry-run` against the affected project and review the report.
3. Run `rescue all` to execute inspect, export, and validate.
4. Move only the transport folder or release ZIP to a clean machine.
5. Run `validate` again on the clean machine.
6. Run `restore` on the clean machine.

推荐流程：

1. 工具复制到机器后，先运行 `self-test`。
2. 对受影响项目运行 `dry-run`，先查看报告。
3. 运行 `rescue all`，自动完成检查、导出和校验。
4. 只把运输目录或发布 ZIP 移动到干净机器。
5. 在干净机器上再次运行 `validate`。
6. 在干净机器上运行 `restore`。

## Recovery Conclusions

Reports use these recovery conclusions:

报告中的恢复结论含义如下：

| Conclusion | Meaning |
| --- | --- |
| `recoverable` | A trusted source exists, and the file is included in a valid transport or can be restored from it. |
| `needs-clean-machine-restore` | The transport is valid, but restoring original file names on the current machine may trigger locking again. Restore on a clean machine. |
| `unrecoverable-without-clean-copy` | The source file is locked and no trusted Git, backup, clean directory, or transport copy is available. |

| 结论 | 含义 |
| --- | --- |
| `recoverable` | 存在可信来源，文件已进入有效运输包，或可以从运输包还原。 |
| `needs-clean-machine-restore` | 运输包有效，但当前机器还原原始文件名可能再次触发锁定，建议去干净机器还原。 |
| `unrecoverable-without-clean-copy` | 源文件已锁，并且没有 Git、备份、干净目录或运输包中的可信副本。 |

## Command Reference

### `inspect`

Detects project type, Git status, locked files, recoverability, and recommended export method.

识别项目类型、Git 状态、锁文件、可恢复性和推荐导出方式。

```powershell
.\rescue.cmd inspect -Source D:\path\to\project
```

### `dry-run`

Plans an export without copying transport files. By default it writes `project-rescue-dry-run-report.json`.

只规划导出，不复制运输文件。默认写入 `project-rescue-dry-run-report.json`。

```powershell
.\rescue.cmd dry-run -Source D:\path\to\project -Destination D:\path\to\transport
```

### `export`

Creates a `.rescue` transport directory and a manifest. Git repositories export committed `HEAD` files first, then safe readable worktree files. Ordinary directories use automatic include and exclude presets.

生成 `.rescue` 运输目录和 manifest。Git 仓库优先导出 `HEAD` 中的已提交文件，再补充安全可读的工作区文件。普通目录使用自动 include 和 exclude 预设。

```powershell
.\rescue.cmd export -Source D:\path\to\project -Destination D:\path\to\transport -Force
```

### `validate`

Checks manifest structure, file existence, SHA-256 values, and locked-file markers without restoring files.

校验 manifest 结构、文件存在性、SHA-256 和锁标记，不还原文件。

```powershell
.\rescue.cmd validate -Source D:\path\to\transport
```

### `rescue all`

Runs `inspect`, `export`, and `validate`. It does not restore original file names on the current machine.

执行 `inspect`、`export` 和 `validate`。它不会在当前机器还原原始文件名。

```powershell
.\rescue.cmd rescue all -Source D:\path\to\project -Destination D:\path\to\transport -Force
```

### `restore`

Restores a transport folder to the original project structure. Use this on a clean trusted machine.

把运输目录还原成原始项目结构。建议在干净可信机器上运行。

```powershell
.\rescue.cmd restore -Source D:\path\to\transport -Destination D:\path\to\restored-project -Force
```

### `scan`

Scans a directory for known lock markers and writes a lightweight report.

扫描目录中的已知锁标记，并写入轻量报告。

```powershell
.\rescue.cmd scan -Source D:\path\to\project
```

### `bundle`

Creates a Git bundle from a repository when Git history is available.

在 Git 历史可用时创建 Git bundle。

```powershell
.\rescue.cmd bundle -Repo D:\path\to\repo -Bundle D:\backup\project.bundle -Force
```

### `suffix-export` and `suffix-restore`

Legacy suffix transport commands remain available for compatibility.

旧版后缀运输命令仍保留用于兼容。

```powershell
.\rescue.cmd suffix-export -Source D:\path\to\project -Destination D:\path\to\transport -Force
.\rescue.cmd suffix-restore -Source D:\path\to\transport -Destination D:\path\to\restored -Force
```

### PowerShell entry

Use PowerShell directly when needed:

需要时也可以直接使用 PowerShell：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\rescue.ps1 help
```

PowerShell 7 can use the same script through `pwsh`:

PowerShell 7 可使用同一个脚本：

```powershell
pwsh ./rescue.ps1 help
```

## Reports and Manifest

Common report files:

常见报告文件：

| File | Purpose |
| --- | --- |
| `project-rescue-inspect-report.json` | Project type, source status, lock summary, and recommendation. |
| `project-rescue-dry-run-report.json` | Planned files, skipped files, path conflicts, and recovery conclusion. |
| `project-rescue-export-report.json` | Exported files, skipped files, hashes, and summary. |
| `project-rescue-validate-report.json` | Transport validation result and warnings. |
| `project-rescue-restore-report.json` | Restored files, hash checks, failures, and conclusion. |
| `project-rescue-all-report.json` | Combined result from `rescue all`. |
| `project-rescue-manifest.json` | Transport manifest used by validate and restore. |

| 文件 | 用途 |
| --- | --- |
| `project-rescue-inspect-report.json` | 项目类型、来源状态、锁文件摘要和建议。 |
| `project-rescue-dry-run-report.json` | 计划导出的文件、跳过文件、路径冲突和恢复结论。 |
| `project-rescue-export-report.json` | 已导出文件、跳过文件、hash 和摘要。 |
| `project-rescue-validate-report.json` | 运输目录校验结果和 warning。 |
| `project-rescue-restore-report.json` | 已还原文件、hash 校验、失败项和结论。 |
| `project-rescue-all-report.json` | `rescue all` 的组合结果。 |
| `project-rescue-manifest.json` | validate 和 restore 使用的运输 manifest。 |

The manifest uses `/` as the internal path separator. Files are written with the platform path separator during restore.

manifest 内部路径统一使用 `/`。还原落盘时会转换为当前系统路径分隔符。

## What Gets Exported

Git repositories:

Git 仓库：

- Committed files from `HEAD` are preferred.
- Safe, readable, not-locked worktree files can be added.
- Locked files are skipped and recorded as metadata only.

- 优先导出 `HEAD` 中的已提交文件。
- 安全、可读、未锁定的工作区文件可被补充导出。
- 已锁文件会跳过，只记录元数据。

Ordinary directories:

普通目录：

- Source files, config files, documentation, and useful assets are collected by default.
- Common generated directories are skipped, including `node_modules`, `dist`, `build`, `.next`, `__pycache__`, `target`, `bin`, `obj`, and `vendor`.
- `rescue.config.json` can override include, exclude, transport extension, and suffix mode.

- 默认收集源码、配置、文档和有用资源。
- 默认跳过常见生成目录，包括 `node_modules`、`dist`、`build`、`.next`、`__pycache__`、`target`、`bin`、`obj` 和 `vendor`。
- 可用 `rescue.config.json` 覆盖 include、exclude、运输扩展名和后缀模式。

## Locked Files

Locked files are never copied into the transport as evidence packages. The tool only reads enough information to classify the file and calculate metadata.

已锁文件不会作为证据包复制进运输目录。工具只读取用于识别和记录元数据所需的信息。

The report may contain:

报告可能包含：

- Original path.
- Size.
- SHA-256.
- Detection time.
- Status.
- Reason.

- 原始路径。
- 大小。
- SHA-256。
- 检测时间。
- 状态。
- 原因。

If a locked file has no trusted source, the expected conclusion is `unrecoverable-without-clean-copy`.

如果已锁文件没有可信来源，预期结论是 `unrecoverable-without-clean-copy`。

## Portable Release

Recommended files to copy for multi-user use:

建议复制给多用户使用的文件：

- `rescue.cmd`
- `rescue.ps1`
- `src/`
- `tests/`
- `README.md`
- `README.bilingual.md`
- `RELEASE.md`

Create a ZIP release:

创建 ZIP 发布包：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\package.ps1
```

The release ZIP and SHA-256 file are written to `dist/`.

发布 ZIP 和 SHA-256 校验文件会写入 `dist/`。

## Troubleshooting

### Execution policy blocks the script

Use the provided command entry:

如果执行策略拦截脚本，使用下面的入口：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\rescue.ps1 help
```

### Git commands fail

Install Git or use directory-based export from a clean copy.

安装 Git，或从干净副本使用普通目录导出。

### `validate` reports missing files

The transport folder is incomplete. Re-run `export` or `rescue all` from the trusted source.

运输目录不完整。请从可信来源重新运行 `export` 或 `rescue all`。

### `validate` reports hash mismatch

The transport content changed after export. Treat it as untrusted until regenerated or verified from another clean source.

运输内容在导出后发生变化。在重新生成或通过其他干净来源确认前，应视为不可信。

### Restore creates locked files again

The current machine may still have the lock mechanism active. Move the validated transport to a clean machine and restore there.

当前机器可能仍存在触发锁定的机制。请把已校验运输目录移动到干净机器后再还原。

## FAQ

### Can this tool decrypt locked files?

No. It only restores from trusted clean sources such as Git, backups, clean directories, or existing transport folders.

不能。本工具只从 Git、备份、干净目录或已有运输目录等可信明文来源恢复。

### Does this tool keep a locked-file evidence package?

No. By default it does not copy locked file contents. Reports contain metadata only.

不会。默认不复制锁文件内容，报告只包含元数据。

### What if a file is locked and no clean copy exists?

The tool reports `unrecoverable-without-clean-copy`.

工具会报告 `unrecoverable-without-clean-copy`。

### Why can validate pass while restore is still risky?

`validate` checks the transport. `restore` writes original file names back to disk. If the current machine still triggers locking, restore should be done on a clean machine.

`validate` 校验的是运输目录。`restore` 会把原始文件名写回磁盘。如果当前机器仍会触发锁定，应在干净机器上还原。

## Operational Boundary

Use this tool only for projects you own or are authorized to recover. For incident response, combine this tool with a separate security process for containment, malware analysis, forensic preservation, and system cleanup.

只在你拥有或被授权恢复的项目上使用本工具。若用于安全事件处理，请把隔离、恶意程序分析、取证留存和系统清理交给单独的安全流程处理。
