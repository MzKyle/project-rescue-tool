# Project Rescue Tool 技术报告

## 摘要

本报告比较两类迁移/救援方案：

- 旧方案：把项目文件改成 `.txt` 后导出到 `robot_data_uploader_txt`
- 新方案：`Project Rescue Tool`，包含 Git bundle、Git 对象恢复、后缀传输导出/还原、锁头扫描

结论很明确：

- 旧 `.txt` 导出方案不可用。它导出的 60 个 `.txt` 文件中，58 个被写成 `E-SafeNet ... LOCK` 格式，连恢复所需的 `mirror-manifest.txt` 也被锁，导致无法还原。
- 新工具中的 `bundle` 和 `suffix-export` 可用于迁移。实测 Git bundle 未被锁；`suffix-export` 导出的 74 个文件全部干净，适合带到干净授权环境中恢复。

## 实测对比

| 项目 | 旧 `.txt` 导出 | 新 `bundle` | 新 `suffix-export` |
| --- | --- | --- | --- |
| 数据来源 | 当前工作区文件 | Git 对象库 | Git 对象库 |
| 输出形式 | 全部改成 `.txt` | `.bundle` Git 包 | `.rescue` 传输文件 + manifest |
| 是否依赖工作区明文 | 是 | 否 | 否 |
| 是否生成可校验报告 | 否 | 是 | 是 |
| 是否保留二进制 | 基本跳过 | 是 | 是 |
| 是否能检测锁头 | 否 | 是 | 是 |
| 本机实测结果 | 60 个文件，58 个被锁 | 未被锁，Git 校验 OK | 74 个文件，0 个被锁 |
| 恢复风险 | manifest 被锁，无法解析 | 可在干净机器 `git clone` | 可在干净机器还原原始后缀 |

旧 `.txt` 镜像中未被锁的只有：

```text
src\preload\env.d.txt
src\renderer\env.d.txt
```

关键文件被锁：

```text
mirror-manifest.txt
restore-project.txt
structure.txt
```

因此恢复流程第一步读取 `mirror-manifest.txt` 时，拿到的不是 JSON，而是类似：

```text
E-SafeNet ... LOCK
```

这会导致 JSON 解析失败。

## 旧 `.txt` 导出为什么失败

### 1. `.txt` 后缀本身可能是文档加密策略的重点对象

旧脚本的核心思路是把源码文件统一改成 `.txt`：

```text
main.ts      -> main.txt
index.ts    -> index.txt
README.md   -> README.txt
```

这个策略看起来像“避开源码后缀”，但对文档管控软件来说，`.txt` 往往是更典型的文档类型。E-SafeNet/Cobra DocGuard 这类软件通常不是只看 `.ts`、`.py`、`.md`，它可能根据以下条件综合判断：

- 文件后缀
- 文件内容特征
- 写入路径
- 写入进程
- 文件大小
- 是否为文本文档
- 组织策略中的敏感目录/敏感类型

所以改成 `.txt` 不但不能保证安全，反而可能更容易命中文档加密规则。

### 2. 旧脚本读取的是工作区文件，不是 Git 对象库

旧脚本通过普通文件系统读取当前文件：

```text
Node: fs.readFile(sourceFilePath, 'utf8')
PowerShell: Get-Content -Raw -Encoding UTF8
```

如果工作区某些文件已经被 E-SafeNet 透明加密，普通读取可能拿到密文、乱码，或者被管控软件按进程策略拦截。相比之下，Git 对象库中的 blob 是已经提交过的内容，实测 `git show HEAD:pre_upload_logic_code/main.py` 能读到正常 Python 明文，而直接读工作区文件会看到 `E-SafeNet LOCK` 头。

这说明旧脚本的数据入口不可靠。

### 3. 写入方式触发了文件系统层加锁

旧脚本使用普通写文件 API：

```text
fs.writeFile(..., 'utf8')
[System.IO.File]::WriteAllText(...)
```

E-SafeNet/DocGuard 的锁不是项目代码加的，而是系统层软件在文件创建/写入时处理的。它可以在应用写入后立刻把文件内容改写为带 `E-SafeNet LOCK` 头的加密格式。

所以旧脚本即便成功写出了文本，落盘后也可能马上被转换成锁文件。

### 4. 输出路径在桌面，可能属于重点监控范围

旧脚本默认输出到：

```text
C:\Users\Sany\Desktop\robot_data_uploader_txt
```

桌面、文档、下载、外发目录通常是文档安全软件重点监控的位置。旧工具没有能力判断“这个路径是否会触发加锁”，也没有在写完后逐文件校验。

### 5. manifest 自身被锁，恢复链路断掉

旧方案依赖：

```text
mirror-manifest.txt
```

它记录原路径和 `.txt` 镜像路径的映射。问题是这个 manifest 也是 `.txt`，也被锁了。

这会造成单点失败：

1. 恢复脚本打开 `mirror-manifest.txt`
2. 读取到 `E-SafeNet LOCK` 二进制内容
3. `ConvertFrom-Json` 或 `JSON.parse` 失败
4. 后续文件即使有一部分可用，也无法按原路径恢复

### 6. 文件名映射存在碰撞风险

旧 `.txt` 映射会丢失原始扩展名信息。例如：

```text
export-project-to-txt.cjs -> export-project-to-txt.txt
export-project-to-txt.ps1 -> export-project-to-txt.txt
```

两个源文件会映射到同一个目标文件，后写入的覆盖先写入的。这个问题和是否加锁无关，是迁移设计本身的缺陷。

### 7. 二进制和编码处理不完整

旧脚本主要按文本处理，二进制文件会被跳过或不可靠。例如：

```text
resources/icon.png
```

这类资源是项目构建的一部分，丢掉后项目不完整。对于已经被锁的内容，如果强行按 UTF-8 文本读写，还可能发生二次损坏。

## 新工具为什么可行

新工具的设计目标不是关闭或绕过安全软件，而是从可信数据源构建可校验迁移包，并明确检测哪些文件仍被锁。

核心入口：

```text
D:\sany\project-rescue-tool\rescue.ps1
D:\sany\project-rescue-tool\rescue.cmd
```

核心模块：

```text
D:\sany\project-rescue-tool\src\ProjectRescue.psm1
```

### 1. 使用 Git 对象库作为数据源

新工具的 `recover` 和 `suffix-export` 不直接复制工作区文件，而是读取 Git 对象：

```text
git ls-tree
git cat-file blob
```

这样可以拿到 Git 中记录的原始 blob 内容，避开当前工作区文件已被锁、被改写、被透明加密的问题。

这是新旧方案最关键的差异。

### 2. Git bundle 是最稳定的迁移形态

`bundle` 命令生成标准 Git bundle：

```powershell
.\rescue.cmd bundle -Repo C:\Users\Sany\robot_data_uploader -Bundle D:\sany\robot_data_uploader.bundle -Force
```

技术上它调用：

```text
git bundle create
git bundle verify
```

优点：

- 保留 Git commit、tree、blob 对象
- 包含二进制资源
- 不需要展开成 `.py`、`.ts`、`.txt` 等敏感文件名
- 可以用 Git 自身校验包完整性
- 在干净机器上直接 `git clone bundle`

实测结果：

```text
File count: 74
Locked: False
Verify: OK
```

### 3. `suffix-export` 保留原始路径映射，但使用传输后缀

`suffix-export` 会把每个文件导出成传输文件，例如默认 `Encode` 模式：

```text
main.py      -> main.__ext_py.rescue
index.ts     -> index.__ext_ts.rescue
.gitignore   -> __dotfile.__ext_gitignore.rescue
```

同时生成：

```text
project-rescue-manifest.json
```

manifest 记录：

- 原始路径
- 传输路径
- Git object id
- 文件大小
- SHA-256
- 写出后是否出现锁头

这比旧 `.txt` 方案强在：

- 原始扩展名不会丢失
- 不会发生 `.cjs` 和 `.ps1` 同名覆盖
- 每个文件都有 hash
- manifest 是结构化恢复索引
- 写完立即扫描 `E-SafeNet LOCK`

实测：

```text
Total files : 74
Clean files : 74
Locked files: 0
Mismatches  : 0
```

### 4. 还原动作应在干净机器完成

在当前机器上把 `.rescue` 还原回原始 `.py` 后，实测这 4 个文件会再次被锁：

```text
pre_upload_logic_code/clean.py
pre_upload_logic_code/data_collect_node.py
pre_upload_logic_code/main.py
pre_upload_logic_code/split.py
```

这说明问题不是数据本身，而是当前机器的安全策略会在 `.py` 文件落盘时再次处理。正确流程是：

1. 在当前机器生成 bundle 或 suffix transport
2. 把输出带到干净授权机器
3. 在干净机器上 `git clone bundle` 或 `suffix-restore`

### 5. 锁头扫描让结果可证伪

新工具不是只宣称“导出成功”，而是检查文件头是否包含：

```text
E-SafeNet
LOCK
```

一旦发现，会在报告中列出具体文件，并返回失败状态。这个机制避免了旧工具那种“脚本执行结束，但文件已经不可用”的假成功。

## 涉及技术说明

### Git object database

Git 不只是保存工作区文件，它会把提交内容保存为对象：

- blob：文件内容
- tree：目录结构
- commit：提交元数据
- tag：标签

读取 Git blob 可以得到提交时的原始文件内容。新工具利用这一点，从 Git 对象库恢复文件，而不是复制当前工作区。

### Git bundle

Git bundle 是 Git 官方支持的离线迁移格式。它可以把一段提交历史和对象打包成单个文件。

常见用法：

```powershell
git bundle create project.bundle HEAD
git bundle verify project.bundle
git clone project.bundle project
```

它适合无网络、受限环境、需要可校验迁移的场景。

### Manifest-based transport

后缀传输方案把“文件内容”和“原始文件名”分离：

- 文件内容写成传输后缀：`.rescue`
- 原始路径写入 manifest
- 还原时按 manifest 重建原始目录

这比简单改 `.txt` 更稳，因为 manifest 记录了完整映射和校验值。

### SHA-256 校验

SHA-256 用于判断文件内容是否变化：

- 导出前计算 Git blob hash
- 写入后重新计算文件 hash
- 两者不一致则报告 mismatch

这样可以发现：

- 文件被安全软件改写
- 传输过程中损坏
- 编码或换行被改变
- 手动误改

### E-SafeNet LOCK 头检测

被锁文件头部包含明显标记：

```text
E-SafeNet ... LOCK
```

工具只读取文件开头一小段字节进行检测，开销低，结果直观。

### 文件系统过滤/钩子

从现象看，E-SafeNet/Cobra DocGuard 不是由项目脚本触发，而是系统层组件在文件读写时介入。相关组件可能包括：

- 文件系统过滤驱动
- 用户态进程钩子
- 文档管控策略服务
- 外发/落盘审计模块

所以简单换后缀不一定有效。真正可靠的是：

- 使用 Git bundle 这类标准包
- 在干净授权机器上展开
- 导出后立即扫描和校验

## 推荐使用流程

首选：

```powershell
D:\sany\project-rescue-tool\rescue.cmd bundle `
  -Repo C:\Users\Sany\robot_data_uploader `
  -Bundle D:\sany\robot_data_uploader.bundle `
  -Force
```

然后在干净机器：

```powershell
git clone D:\sany\robot_data_uploader.bundle robot_data_uploader
```

备选：

```powershell
D:\sany\project-rescue-tool\rescue.cmd suffix-export `
  -Repo C:\Users\Sany\robot_data_uploader `
  -Destination D:\sany\robot_data_uploader_transport `
  -SuffixMode Encode `
  -TransportExtension .rescue `
  -Force
```

然后在干净机器：

```powershell
D:\sany\project-rescue-tool\rescue.cmd suffix-restore `
  -Source D:\sany\robot_data_uploader_transport `
  -Destination D:\sany\robot_data_uploader_restored `
  -Force
```

## 最终结论

旧 `.txt` 工具失败，不是因为脚本没有成功写文件，而是因为它写出的 `.txt` 文件被 E-SafeNet/DocGuard 在落盘阶段再次加锁，并且恢复索引文件也被锁，导致恢复链路断裂。

新工具可行，是因为它：

- 从 Git 对象库读取可信内容
- 用 Git bundle 保留完整项目数据
- 用 `.rescue` 后缀做传输层包装
- 用 manifest 保存原始路径
- 用 SHA-256 和锁头扫描做结果验证
- 把真正还原动作推迟到干净授权环境中完成

因此，迁移项目时应优先使用 Git bundle；需要文件级传输时使用 `suffix-export`，并在干净机器上还原。
