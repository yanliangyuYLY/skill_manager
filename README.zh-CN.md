<div align="center">

<img src="Resources/AppIcon.png" width="128" height="128" alt="Skill Manager 应用图标" />

# Skill Manager

**面向 AI Agent 重度用户的原生 macOS 本地 Skill 资产管理中心 —— 中心存底、真实目录校验同步、人类可读简介、内置 MCP 控制。**

[English](README.md) · [简体中文](README.zh-CN.md)

[![Platform](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white)](https://github.com/yanliangyuYLY/skill_manager/releases)
[![Swift](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)](Package.swift)
[![UI](https://img.shields.io/badge/SwiftUI-原生界面-0A84FF)](SkillManager/Views)
[![MCP](https://img.shields.io/badge/MCP-13%20工具%20(stdio)-6E56CF)](#mcp-server-集成指南)
[![Release](https://img.shields.io/github/v/release/yanliangyuYLY/skill_manager?include_prereleases&label=Release)](https://github.com/yanliangyuYLY/skill_manager/releases)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-blue)](LICENSE)

</div>

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/main-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/main-light.png" />
    <img src="docs/screenshots/main-light.png" alt="Skill Manager 主界面" width="960" />
  </picture>
</div>

<details>
<summary><strong>更多界面截图：扫描与纳管 / 同名冲突行级 Diff 对比</strong></summary>
<br />
<p align="center">
  <img src="docs/screenshots/scan-ingest.png" alt="扫描与纳管弹窗" width="760" />
</p>
<p align="center">
  <img src="docs/screenshots/conflict-diff.png" alt="同名冲突行级差异对比" width="760" />
</p>
</details>

---

## 为什么需要 Skill Manager？

当你同时使用 **Claude Code**、**Cursor**、**Codex**、**Gemini CLI**、**Antigravity** 等多个 AI Agent 工具时，本地的 `SKILL.md` 目录很快会面临三个痛点：

1. **资产分散，难以盘点**：Skill 散落在各个工具的隐藏目录（`~/.claude/skills`、`~/.cursor/skills` 等）和不同的代码仓库里，无法一眼看清本机装了什么。
2. **上下文膨胀 vs 不敢删除**：全部启用会撑爆大模型的 Context Window、导致指令互相干扰；直接删除又怕以后想用时找不到。
3. **可读性差**：`SKILL.md` 中的原生 `description` 是写给大模型看的英文触发规则，人眼很难一眼看懂它的真实用途。

**Skill Manager** 采用 **中心库（Central Vault）+ 真实目录校验同步（Verified Copy Sync）+ 旁路元数据（Sidecar Metadata）** 架构，以单一事实来源（SSOT）解决上述问题：

```mermaid
flowchart LR
    Vault["中心库 (~/.skill-vault/)<br/>Skill 原始实体目录"]
    Manifest["vault-manifest.json<br/>人话简介、备注、标签、场景预设"]

    Vault --- Manifest
    Vault -- 真实目录校验同步 --> Claude["~/.claude/skills"]
    Vault -- 真实目录校验同步 --> Cursor["~/.cursor/skills"]
    Vault -- 真实目录校验同步 --> Codex["~/.codex/skills"]
    Vault -- 真实目录校验同步 --> Antigravity["~/.gemini/config/skills"]
    Vault -- 真实目录校验同步 --> Project["~/Projects/your-app/.claude/skills"]
```

- **中心库存底**：所有被纳管的 Skill 真身统一存放在 `~/.skill-vault/`（支持自定义路径，天然适合直接 `git init` 备份与多机同步）。
- **真实目录校验同步**：启用时将真实目录复制至目标路径并做完整目录 SHA-256 哈希校验，彻底规避部分工具不追踪软链的兼容性问题。
- **漂移检测与双向同步**：当目标目录副本在外部被修改时，自动标记为 `drifted`（漂移）状态，拒绝静默覆盖或删除；支持显式 **推送** 到目标、**拉回** 中心库或行级差异对比。
- **绝不污染原文件**：所有手写简介、AI 简介、个人备注、标签和场景预设都独立写在 `vault-manifest.json` 中，**严禁修改任何原始 `SKILL.md`**。

---

## 核心特性

- **多 Agent 自动发现与一键纳管**
  - 启动自动探测本机已安装的全局 Agent 目录，并支持配置工作区根目录递归扫描局部项目 Skill。
  - 发现外部“野生”目录后一键 **纳管（Adopt）**：经哈希校验后收入中心库，并保留目标位置真实目录。
  - 智能冲突处理：内容完全一致时自动去重合并；内容存在差异时内置 **Myers 行级 Diff 对比**，支持重命名共存、覆盖中心库（旧版进废纸篓）或跳过。
  - 遗留软链转换：自动识别目标目录中的历史符号链接，并支持一键转换为经校验的真实目录。

- **人类可读简介（提示词 + MCP 工作流）**
  - 三层降级展示：**手写简介 → AI 简介 → 原生 `SKILL.md` 描述**，支持行内编辑备注与标签，以及覆盖全部字段的全局联合搜索。
  - 基于 `SKILL.md` 的 SHA-256 哈希自动检测摘要是否过期：原文件更新后立即高亮提醒。
  - 无需在应用内填写任何 API Key：一键生成结构化提示词交给常用 AI Agent 通过内置 MCP 完成，支持 4 种任务模式：
    - **新增增量整理**
    - **全量补简介并分组**
    - **仅补全简介**
    - **仅智能分组建预设**

- **场景预设包（Profiles）与 Token 预算**
  - 将一组 Skill 打包为工作场景（如「iOS 开发」、「前端工程」、「文档处理」），一键按预设切换对应工具的启用集合。
  - 实时统计单个 Skill 与各挂载目标的估算 Token 占用，帮你把控上下文开销。
  - 自动清理失效引用：删除中心库 Skill 时自动从所有场景移除并清理变空的场景预设。

- **内置原生 MCP Server（`--mcp`）**
  - 应用二进制自带零依赖的 **stdio JSON-RPC 2.0 MCP 服务**，内置 **13 个标准工具**（涵盖 3 大分类）。
  - 在 Claude Code、Cursor、Codex、Antigravity 中直接用自然语言让 AI 帮你查 Skill、增删纳管、切场景、写中文简介或规划分组。

- **工程级文件系统安全底线**
  - **绝不静默删文件**：冲突或移除的目录一律先移入 `~/.skill-vault/.trash/`，内置废纸篓管理界面支持预览与一键还原。
  - **漂移副本保护**：卸载或删除时若目标副本与中心库哈希不一致，默认拒绝直接删除以防丢失本地修改。
  - **跨卷复制哈希校验**：严格执行“复制 → 目录 SHA-256 校验 → 清理原位”，任一步失败自动清理半成品并回滚。
  - **实时监听**：基于 macOS `FSEvents` 实时监听磁盘变动并同步状态。

- **纯原生 macOS 体验**
  - 纯 **Swift 5.9+ / SwiftUI / `@Observable`** 构建，遵循 Apple HIG 三栏原生设计，**零第三方 Swift 包依赖**。
  - 支持浅色 / 深色 / 跟随系统外观、完整键盘快捷键与 Apple Silicon / Intel 通用二进制（Universal Binary）。

---

## 兼容的 Agent 工具与目录

应用启动时会自动探测磁盘上存在的常见 Agent 目录，也支持在设置中自由增删任意自定义路径与本地项目：

| 工具 / 范围 | 默认目录 | 自动探测 |
| :--- | :--- | :---: |
| **Claude Code** | `~/.claude/skills` | 支持 |
| **Cursor** | `~/.cursor/skills` | 支持 |
| **Codex** | `~/.codex/skills` | 支持 |
| **Gemini CLI** | `~/.gemini/skills` | 支持 |
| **Antigravity** | `~/.gemini/config/skills` | 支持 |
| **Agents** | `~/.agents/skills` | 支持 |
| **Grok** | `~/.grok/skills` | 支持 |
| **本地项目目录** | `<项目>/.claude/skills`、`<项目>/.agent/skills` 等 | 工作区扫描 / 手动添加 |

---

## 安装与使用

### 系统要求

- **macOS 14.0 (Sonoma)** 及以上（Apple Silicon & Intel 通用二进制）

### 方式一：从 GitHub Releases 下载（推荐）

1. 前往 [**GitHub Releases**](https://github.com/yanliangyuYLY/skill_manager/releases) 下载最新版本的压缩包 / 安装包。
2. 将 `SkillManager.app` 拖入 `/Applications/`（应用程序）目录。
3. 打开 **Skill Manager** 即可自动扫描本机已有 Skill。

> [!NOTE]
> **首次打开提示**：由于应用需要直接管理 `~/.claude`、`~/.cursor` 等用户隐藏目录及任意本地项目目录，本项目采用非 App Store 分发（关闭 App Sandbox）。若首次打开遇到 macOS 门禁提示，可右键点击 `SkillManager.app` 选择 **打开**，或在终端执行：
> ```bash
> xattr -dr com.apple.quarantine /Applications/SkillManager.app
> ```

### 方式二：从源码构建与打包

需要安装完整版 **Xcode**（Swift 5.9+ 工具链）：

```bash
git clone https://github.com/yanliangyuYLY/skill_manager.git
cd skill_manager

# 编译通用二进制 .app，安装至 /Applications 并自动启动
./scripts/build-app.sh --install --open
```

运行全部单元测试：

```bash
swift test
```

---

## MCP Server 集成指南

Skill Manager 内置标准 stdio MCP 服务（`skill-manager`），底层复用与桌面端完全一致的安全服务层（`VaultService` 与 `DirectoryMountManager`）。通过 MCP 完成的任何变更都会实时落盘并同步刷新桌面端界面。

### 客户端配置

将以下配置添加到你的 MCP 客户端（Claude Code、Cursor、Codex、Antigravity 等），也可以直接在应用内 **设置（`⌘,`）→ MCP** 一键复制当前本机配置：

```json
{
  "mcpServers": {
    "skill-manager": {
      "command": "/Applications/SkillManager.app/Contents/MacOS/SkillManager",
      "args": ["--mcp"]
    }
  }
}
```

> [!TIP]
> 如果你修改了默认中心库路径（非 `~/.skill-vault`），可在 `args` 中追加 `["--mcp", "--vault", "/你的中心库路径"]`，或设置环境变量 `SKILL_MANAGER_VAULT`。

### 内置 MCP 工具清单（共 13 项）

| 分类 | 工具名称 | 权限 | 说明 |
| :--- | :--- | :---: | :--- |
| **工具挂载控制** | `list_targets` | 只读 | 同步磁盘状态，列出所有全局工具、本地项目、已挂载 Skill、Token 占用与预设 |
| **工具挂载控制** | `list_skills` | 只读 | 按关键字、标签、目标工具或挂载状态检索中心库 Skill 与简介 |
| **工具挂载控制** | `set_target_skills` | 变更 | 以 `exact` / `add` / `remove` 模式编排目标工具的 Skill，支持 `dry_run` 预览 |
| **工具挂载控制** | `clear_target_skills` | 变更 | 一键无损卸载指定工具上全部受管 Skill（中心库保留，未纳管野生目录自动跳过） |
| **工具挂载控制** | `apply_profile` | 变更 | 将场景预设应用到目标工具，支持 `exact` / `additive` 模式与 `dry_run` 预览 |
| **Skill 生命周期与场景** | `add_skill` | 变更 | 从本机路径导入或纳管野生目录到中心库（校验哈希），支持同步写入简介与增量归类场景 |
| **Skill 生命周期与场景** | `delete_skill` | 变更 | 卸载同步副本并将中心库目录移入 `.trash`，自动剔除场景失效引用并默认保护漂移副本 |
| **Skill 生命周期与场景** | `update_skill_profiles` | 变更 | 将单个 Skill 增量加入已有/新建场景预设或从中移出（变空自动删除） |
| **简介与智能分组** | `list_skills_needing_summary` | 只读 | 筛选缺失或过期的 AI 简介候选列表（自动跳过已有手写简介项） |
| **简介与智能分组** | `get_skill_markdown` | 只读 | 只读获取指定 Skill 的 `SKILL.md` 原文与 SHA-256 哈希 |
| **简介与智能分组** | `update_skill_summaries` | 变更 | 批量写回中文简介并对齐基准哈希至 `vault-manifest.json` |
| **简介与智能分组** | `list_skills_for_grouping` | 只读 | 返回全部 Skill 简介、Token 估算与现有场景预设，辅助规划分组 |
| **简介与智能分组** | `upsert_skill_profiles` | 变更 | 批量创建或更新工作场景预设（`profiles`），不改动 Skill 原始目录 |

**接入后可以直接这样对 AI 说：**
- *“帮我看看 Cursor 现在挂载了哪些 Skill，总共占了多少 Token？”*
- *“把 Claude Code 切换到前端开发场景预设，先用 dry_run 给我看下变更。”*
- *“把 `~/Downloads/my-new-skill` 纳管进中心库，读完 `SKILL.md` 后写一句中文简介并归入对应场景。”*
- *“找出所有缺少中文简介的 Skill，读完它们的 `SKILL.md` 后批量补全简介。”*

---

## 常用快捷键

| 快捷键 | 功能 |
| :--- | :--- |
| `⌘R` | 重新扫描全部挂载目标与项目工作区 |
| `⇧⌘N` | 新建场景预设（Profile） |
| `⇧⌘G` | 打开 AI 简介与智能分组提示词面板 |
| `⌘↩` | 切换详情区 `SKILL.md` / 文件结构预览 |
| `⌘,` | 打开偏好设置（`Vault` / `Paths` / `MCP`） |

---

## 安全说明

- **为什么关闭 App Sandbox？** 本工具的核心职责是在 `~/.claude`、`~/.cursor`、`~/.codex`、`~/.gemini` 与任意代码仓库之间安全同步真实 Skill 目录，关闭沙盒可避免反复的目录授权弹窗打断日常工作流。
- **绝不改写原生 Skill**：程序内对 `SKILL.md` 严格只读；所有清单写入均采用 `.atomic` 原子写入，并按固定键序格式化 JSON，方便直接对中心库执行 Git 版本管理。
- **零第三方 API Key 存储**：AI 简介与智能分组全部通过结构化提示词交由你已接入 MCP 的 AI Agent 执行，应用内不收集也不保存任何 API Key。

---

## 参与贡献与开源协议

欢迎在 [yanliangyuYLY/skill_manager](https://github.com/yanliangyuYLY/skill_manager) 提交 Issue 与 Pull Request。

本项目基于 [GNU General Public License v3.0 (GPL-3.0)](LICENSE) 协议开源。

> 基于 Swift 与 SwiftUI 为 macOS 原生构建。
