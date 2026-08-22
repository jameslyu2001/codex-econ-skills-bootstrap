# Codex Economics Skills Bootstrap

这是一个公开的跨平台安装仓库，用于把 38 个经济学研究 skills 安装到多台 Windows 或 macOS 电脑上的 Codex。

第三方内容不会复制进本仓库。安装器按 [`manifests/skills.lock.json`](manifests/skills.lock.json) 从七个上游仓库的完整固定 commit 下载，在本机转换为对应的 Codex skill 名称；这样既可复现，也避免公开再分发许可证不明的正文。

## 38 个 skills

- `clo-*`：14 个
- `mixtape-*`：11 个
- `blattman-*`：6 个
- `ars-*`：4 个
- `aea-replication-readme`
- `autoresearch-program`
- `the-editor-review`

精确名称、来源路径和 commit 全部记录在 lock manifest 中。

## Windows 一键安装

需要 Git 和 PowerShell 7：

```powershell
gh repo clone jameslyu2001/codex-econ-skills-bootstrap
cd codex-econ-skills-bootstrap
.\install-windows.ps1
```

验证：

```powershell
.\doctor-windows.ps1
```

## macOS 一键安装

需要 Git、Python 3 和系统 Bash 3.2+：

```bash
gh repo clone jameslyu2001/codex-econ-skills-bootstrap
cd codex-econ-skills-bootstrap
chmod +x install-macos.sh doctor-macos.sh
./install-macos.sh
```

验证：

```bash
./doctor-macos.sh
```

## 安装位置

安装器遵循 Codex 当前的 user skill 位置：

1. 如果 `~/.agents/skills` 已存在，安装到这里。
2. 否则如果 legacy `~/.codex/skills` 已存在，继续使用它。
3. 两者都不存在时，创建 `~/.agents/skills`。

也可明确指定隔离目录：

```powershell
.\install-windows.ps1 -TargetRoot "D:\codex-skills"
```

```bash
./install-macos.sh --target-root "$HOME/codex-skills"
```

## 安全选项

先预览 38 个映射，不下载、不写文件：

```powershell
.\install-windows.ps1 -DryRun
```

```bash
./install-macos.sh --dry-run
```

默认行为是：

- 每个上游仓库只 clone 一次，并 checkout manifest 中的固定 commit。
- 在临时目录完整组装和验证全部 38 项后才安装。
- 已存在且内容相同的 skill 幂等跳过。
- 已存在但内容不同的 skill 会停止，不会静默覆盖。
- `-Force` / `--force` 会先备份旧目录，再替换。
- 成功或失败都会清理临时 clone。

强制更新示例：

```powershell
.\install-windows.ps1 -Force
```

```bash
./install-macos.sh --force
```

## 许可证边界

四个上游在核查时没有可确认的再分发许可证，因此本公开仓库采用 thin bootstrapper，而不是 vendoring。已确认的 MIT 与 CC BY-NC 来源也仍在安装时下载并保留来源信息。详情见 [`THIRD_PARTY.md`](THIRD_PARTY.md)。

仓库中的五个 `overlays/` 是独立编写的 Codex wrapper；安装时会把固定 commit 的参考材料放到各 skill 的 `references/` 目录。

## 测试

```powershell
.\tests\static-check.ps1
```

```bash
bash tests/static-check.sh
```

安装后请重启 Codex，使新的 skills 被重新发现。Skill 目录和发现机制以 [OpenAI 官方 Skills 文档](https://developers.openai.com/codex/skills/) 为准。

## 仓库文件

- `manifests/skills.lock.json`：38 项名称、来源、commit、源路径和许可证状态
- `install-windows.ps1` / `install-macos.sh`：跨平台安装器
- `doctor-windows.ps1` / `doctor-macos.sh`：安装诊断
- `overlays/`：五个原创 wrapper
- `THIRD_PARTY.md`：来源与许可证边界
