# 第三方来源与许可证状态

本仓库只保存来源元数据和原创 Codex wrappers，不包含下列上游仓库的正文。安装端必须从 manifest 固定的 commit 直接下载；下载所得内容仍受原作者版权与许可证约束。

`NOASSERTION` 表示本仓库制作时未确认到可用于再分发的明确许可证，不表示作品没有版权，也不表示允许复制或再发布。因此这些上游内容不得 vendoring 到本公开仓库。

| 上游 | 固定 commit | 覆盖目标 | SPDX / 状态 | 本仓库处理方式 |
|---|---|---|---|---|
| [hugosantanna/clo-author](https://github.com/hugosantanna/clo-author) | `d36c408458b0135d2ebf16072da6b0d54864f6fb` | `clo-*` 14 项 | `NOASSERTION`，未核实 | 仅安装时下载 |
| [scunning1975/MixtapeTools](https://github.com/scunning1975/MixtapeTools) | `70634550c086e16abbdc1e65057a17d40852044d` | `mixtape-*` 11 项 | `NOASSERTION`，未核实 | 仅安装时下载；workflow 使用原创 wrapper |
| [chrisblattman/claudeblattman](https://github.com/chrisblattman/claudeblattman) | `12e14d42d5c8af6383019ac27ef91e898e812fc2` | `blattman-*` 6 项 | `MIT`，已核实 | 仅安装时下载；workflow 使用原创 wrapper |
| [Imbad0202/academic-research-skills](https://github.com/Imbad0202/academic-research-skills) | `7ef93e0cb52b93f9909e163aad912255d4471850` | `ars-*` 4 项 | `CC-BY-NC-4.0`，已核实 | 仅安装时下载并保留来源；限非商业用途 |
| [social-science-data-editors/template_README](https://github.com/social-science-data-editors/template_README) | `698bde9e35df8f2661441008fc2572ab8202daca` | `aea-replication-readme` | `CC-BY-NC-4.0`，已核实 | 安装时下载并保留来源；限非商业用途 |
| [karpathy/autoresearch](https://github.com/karpathy/autoresearch) | `228791fb499afffb54b46200aca536f79142f117` | `autoresearch-program` | `NOASSERTION`，未核实 | 上游文件仅安装时下载；仓库内使用原创 wrapper |
| [aspi6246/ClaudeCodeTools](https://github.com/aspi6246/ClaudeCodeTools) | `8d1b9f8dd81e7b453b1e9ab5bf57aa608cb7e671` | `the-editor-review` | `NOASSERTION`，未核实 | 只作外部参考；仓库内使用原创 wrapper |

## 原创 overlays

以下文件由本仓库独立撰写并受根目录 `LICENSE` 约束：

- `overlays/blattman-academic-workflow/SKILL.md`
- `overlays/mixtape-research-workflow/SKILL.md`
- `overlays/aea-replication-readme/SKILL.md`
- `overlays/autoresearch-program/SKILL.md`
- `overlays/the-editor-review/SKILL.md`

这些名称和来源链接用于标识兼容目标与思想来源，不代表上游作者认可本仓库。

## 维护规则

- 更新 commit 前重新核对源路径和许可证。
- 若上游新增明确许可证，只在记录证据后更新本表和 manifest。
- 不把临时 clone、下载缓存、patch 形式的大段上游文本或转换后的提示词提交到仓库。
- 如需分发上游正文，必须先逐项确认许可证允许该用途并保留所需 notices。
