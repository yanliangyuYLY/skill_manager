<div align="center">

<img src="Resources/AppIcon.png" width="128" height="128" alt="Skill Manager App Icon" />

# Skill Manager

**A native macOS asset hub for AI Agent Skills — central vault, verified real-directory sync, human-readable summaries, and built-in MCP control.**

[English](README.md) · [简体中文](README.zh-CN.md)

[![Platform](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple&logoColor=white)](https://github.com/yanliangyuYLY/skill_manager/releases)
[![Swift](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)](Package.swift)
[![UI](https://img.shields.io/badge/SwiftUI-Native-0A84FF)](SkillManager/Views)
[![MCP](https://img.shields.io/badge/MCP-13%20Tools%20(stdio)-6E56CF)](#mcp-server-integration)
[![Release](https://img.shields.io/github/v/release/yanliangyuYLY/skill_manager?include_prereleases&label=Release)](https://github.com/yanliangyuYLY/skill_manager/releases)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-blue)](LICENSE)

</div>

<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/main-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/main-light.png" />
    <img src="docs/screenshots/main-light.png" alt="Skill Manager Main Window" width="960" />
  </picture>
</div>

<details>
<summary><strong>More Screenshots: Scan &amp; Adopt / Conflict Line-by-Line Diff</strong></summary>
<br />
<p align="center">
  <img src="docs/screenshots/scan-ingest.png" alt="Scan and Adopt Sheet" width="760" />
</p>
<p align="center">
  <img src="docs/screenshots/conflict-diff.png" alt="Conflict Diff Comparison Sheet" width="760" />
</p>
</details>

---

## Why Skill Manager?

If you use multiple AI coding agents (**Claude Code**, **Cursor**, **Codex**, **Gemini CLI**, **Antigravity**, etc.), your local `SKILL.md` directories quickly run into three problems:

1. **Scattered assets**: Skills live across hidden global directories (`~/.claude/skills`, `~/.cursor/skills`, ...) and individual project repositories, making it hard to see what you actually have installed.
2. **Context window bloat vs. fear of deleting**: Enabling every skill bloats the LLM context window and causes conflicting triggers, yet deleting unused skills means hunting them down again later.
3. **LLM-facing descriptions aren't human-friendly**: `SKILL.md` frontmatter `description` fields are written as verbose English trigger rules for models, not quick summaries for humans.

**Skill Manager** solves this with a **Single Source of Truth (SSOT)** architecture built on verified real-directory syncing:

```mermaid
flowchart LR
    Vault["Central Vault (~/.skill-vault/)<br/>Original Skill Folders"]
    Manifest["vault-manifest.json<br/>Summaries, Notes, Tags, Profiles"]

    Vault --- Manifest
    Vault -- Verified Copy Sync --> Claude["~/.claude/skills"]
    Vault -- Verified Copy Sync --> Cursor["~/.cursor/skills"]
    Vault -- Verified Copy Sync --> Codex["~/.codex/skills"]
    Vault -- Verified Copy Sync --> Antigravity["~/.gemini/config/skills"]
    Vault -- Verified Copy Sync --> Project["~/Projects/your-app/.claude/skills"]
```

- **Central Vault**: Every adopted skill lives in `~/.skill-vault/` (customizable, easy to back up or version-control with Git).
- **Verified Real-Directory Sync**: Enabling a skill copies the real directory into the target path and verifies the full directory SHA-256 hash—so every agent sees a standard folder without symlink compatibility issues.
- **Drift Detection & Two-Way Sync**: If a mounted target copy is modified locally, Skill Manager flags it as `drifted` instead of silently overwriting or deleting it. You can explicitly **push** from vault to target, **pull** updates back to the vault, or compare differences line by line.
- **Strict Sidecar Metadata**: Skill Manager **never modifies `SKILL.md`** or any original file inside a skill folder. All manual summaries, AI summaries, notes, tags, and workflow profiles are stored separately in `vault-manifest.json`.

---

## Key Features

- **Unified Multi-Agent Discovery & Adoption**
  - Auto-detects installed global agent skill folders and recursively scans workspace roots for project-level skills.
  - One-click **Adopt**: imports unmanaged directories into the vault with hash verification while keeping real directories in place.
  - Smart conflict handling: identical duplicates auto-deduplicate; differing versions can be compared via **Myers line-by-line diff** before choosing to rename, overwrite, or skip.
  - Legacy symlink migration: detects old symbolic links in target directories and supports converting them to verified real directories.

- **Human-Readable Summaries via Prompt + MCP Workflow**
  - Three-tier fallback display: **Manual Summary → AI Summary → Native `SKILL.md` Description**.
  - Records the SHA-256 hash of `SKILL.md` when a summary is written — if the upstream skill changes, Skill Manager flags the summary as stale.
  - Zero API keys required in the app: generate structured prompts (`SummaryPromptSheet`) directly for your preferred AI agent with 4 modes:
    - **Incremental Organize** (newly added or unorganized skills)
    - **Full Summarize & Group**
    - **Summarize Only**
    - **Group & Create Profiles Only**
  - Instant search across folder name, native description, manual/AI summaries, notes, and tags.

- **Workflow Profiles & Token Budget**
  - Group skills into reusable **Profiles** (e.g., *iOS Development*, *Frontend*, *Docs*) and switch an entire agent's active skill set in one click.
  - Real-time estimated **Token Budget** per skill and per target to keep your context window lean.
  - Automatic cleanup: deleting a skill removes stale references from profiles and drops empty profiles automatically.

- **Built-In Native MCP Server (`--mcp`)**
  - The app binary ships with a zero-dependency **stdio JSON-RPC 2.0 MCP Server** exposing **13 tools** across 3 categories.
  - Let Claude Code, Cursor, Codex, or Antigravity inspect your skills, adopt/delete skills, switch profiles, write summaries, or organize profiles automatically using natural language.

- **Filesystem Safety First**
  - **Never silently deletes**: Conflicting or removed directories are moved to `~/.skill-vault/.trash/` with an in-app Trash Manager for preview and one-click restore.
  - **Drift protection on unmount & delete**: Refuses to directly delete a target copy whose content hash differs from the vault unless explicitly confirmed (and still backs it up to `.trash`).
  - **Cross-volume hash verification**: Copies, verifies full directory SHA-256 hashes, then cleans up — rolling back cleanly on mismatch.
  - **Live Sync**: Watches disk changes in real time via macOS `FSEvents`.

- **100% Native macOS Experience**
  - Built with pure **Swift 5.9+ / SwiftUI / `@Observable`** following Apple HIG — zero third-party Swift package dependencies.
  - Native three-column `NavigationSplitView`, dark/light/system appearance, keyboard shortcuts, and Universal Binary (`arm64` + `x86_64`).

---

## Supported Agents & Targets

Skill Manager automatically detects existing global directories on launch and supports adding any custom global or project path:

| Agent / Scope | Default Path | Auto-Detected |
| :--- | :--- | :---: |
| **Claude Code** | `~/.claude/skills` | Yes |
| **Cursor** | `~/.cursor/skills` | Yes |
| **Codex** | `~/.codex/skills` | Yes |
| **Gemini CLI** | `~/.gemini/skills` | Yes |
| **Antigravity** | `~/.gemini/config/skills` | Yes |
| **Agents** | `~/.agents/skills` | Yes |
| **Grok** | `~/.grok/skills` | Yes |
| **Local Projects** | `<project>/.claude/skills`, `<project>/.agent/skills`, or custom | Workspace scan & manual add |

---

## Installation

### Requirements

- **macOS 14.0 (Sonoma)** or later (Apple Silicon & Intel Universal Binary)

### Option 1: Download from GitHub Releases (Recommended)

1. Download the latest release package from [**GitHub Releases**](https://github.com/yanliangyuYLY/skill_manager/releases).
2. Move `SkillManager.app` to `/Applications/`.
3. Launch **Skill Manager**.

> [!NOTE]
> **First-launch Gatekeeper prompt**: Because Skill Manager is distributed outside the Mac App Store (and runs without App Sandbox so it can manage `~/.claude`, `~/.cursor`, and your project folders smoothly), macOS may warn on first launch if the release is ad-hoc signed. You can right-click `SkillManager.app` → **Open**, or run:
> ```bash
> xattr -dr com.apple.quarantine /Applications/SkillManager.app
> ```

### Option 2: Build from Source

Requires full **Xcode** (with Swift 5.9+ toolchain):

```bash
git clone https://github.com/yanliangyuYLY/skill_manager.git
cd skill_manager

# Build Universal Binary .app, install to /Applications, and launch
./scripts/build-app.sh --install --open
```

To run the test suite:

```bash
swift test
```

---

## MCP Server Integration

Skill Manager includes a built-in stdio MCP server (`skill-manager`) that shares the exact same safety layer (`VaultService` & `DirectoryMountManager`) as the desktop app. Changes made via MCP reflect immediately in the UI.

### Client Configuration

Add the following to your MCP client configuration (Claude Code, Cursor, Codex, Antigravity, etc.), or copy it directly from **Settings → MCP** inside the app:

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
> If you use a custom vault directory instead of `~/.skill-vault`, pass `["--mcp", "--vault", "/path/to/your/vault"]` or set the `SKILL_MANAGER_VAULT` environment variable.

### Built-In MCP Tools (13)

| Category | Tool Name | Access | Description |
| :--- | :--- | :---: | :--- |
| **Target Control** | `list_targets` | Read-only | Sync disk state and list all targets, mounted skills, token usage, and profiles |
| **Target Control** | `list_skills` | Read-only | Search vault skills by keyword, tag, target, or mount status |
| **Target Control** | `set_target_skills` | Write | Orchestrate a target's skills in `exact`, `add`, or `remove` mode (supports `dry_run`) |
| **Target Control** | `clear_target_skills` | Write | Safely unmount all managed skills from a target (unmanaged local folders are protected) |
| **Target Control** | `apply_profile` | Write | Apply a workflow profile to a target in `exact` or `additive` mode (supports `dry_run`) |
| **Lifecycle & Profiles** | `add_skill` | Write | Import or adopt a local skill directory into the vault (hash-verified), with optional summary & profile assignment |
| **Lifecycle & Profiles** | `delete_skill` | Write | Unmount synced copies, move vault directory to `.trash`, prune profile refs, and protect drifted copies by default |
| **Lifecycle & Profiles** | `update_skill_profiles` | Write | Incrementally add/remove a single skill across existing or new profiles (drops empty profiles) |
| **Summary & Grouping** | `list_skills_needing_summary` | Read-only | Find skills missing or having stale AI summaries (preserves manual summaries) |
| **Summary & Grouping** | `get_skill_markdown` | Read-only | Read raw `SKILL.md` content and its SHA-256 hash |
| **Summary & Grouping** | `update_skill_summaries` | Write | Batch-write AI summaries and baseline hashes into `vault-manifest.json` |
| **Summary & Grouping** | `list_skills_for_grouping` | Read-only | Export skill summaries, token estimates, and existing profiles for workflow planning |
| **Summary & Grouping** | `upsert_skill_profiles` | Write | Batch-create or update workflow profiles in `vault-manifest.json` |

**Example prompts you can give your AI agent once connected:**
- *"List all skills currently mounted on Cursor and tell me the total token overhead."*
- *"Switch my Claude Code target to the Frontend profile (preview with dry_run first)."*
- *"Adopt `~/Downloads/my-new-skill` into the vault, read its `SKILL.md`, write a concise summary, and assign it to the right profile."*
- *"Find all skills missing a summary, read their `SKILL.md`, and write concise summaries back."*

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌘R` | Rescan all targets and workspace roots |
| `⇧⌘N` | Create a new workflow profile |
| `⇧⌘G` | Open AI Summary & Smart Grouping prompt sheet |
| `⌘↩` | Toggle preview between `SKILL.md` and file tree |
| `⌘,` | Open Settings (`Vault` / `Paths` / `MCP`) |

---

## Safety Notes

- **Why no App Sandbox?** Syncing real skill directories across `~/.claude`, `~/.cursor`, `~/.codex`, `~/.gemini`, and arbitrary local repositories requires unrestricted filesystem access without repetitive folder-permission dialogs.
- **Zero mutation of source skills**: Every read of `SKILL.md` is strictly read-only. Metadata writes use atomic writes to `vault-manifest.json` with deterministic sorted JSON keys for clean Git syncing of your vault.
- **No stored API keys**: Summarization and grouping run through your own MCP-connected AI agent via structured prompts — no third-party API keys are collected or stored.

---

## Contributing & License

Issues and pull requests are welcome at [yanliangyuYLY/skill_manager](https://github.com/yanliangyuYLY/skill_manager).

Licensed under the [GNU General Public License v3.0 (GPL-3.0)](LICENSE).

> Built with Swift & SwiftUI for macOS.
