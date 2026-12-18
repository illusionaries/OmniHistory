<div align="center">

<img src="docs/logo.png" alt="OmniHistory Logo" width="112" height="112" />

# OmniHistory

**Universal Spotlight history indexer for macOS — code editors, AI coding agents, and SSH hosts in `⌘ Space`.**

[![Release](https://img.shields.io/github/v/release/illusionaries/OmniHistory?style=flat-square&logo=github&color=0a84ff)](https://github.com/illusionaries/OmniHistory/releases/latest)
[![Build](https://img.shields.io/github/actions/workflow/status/illusionaries/OmniHistory/release.yml?branch=main&style=flat-square&logo=githubactions&logoColor=white&label=build)](https://github.com/illusionaries/OmniHistory/actions/workflows/release.yml)
[![Platform](https://img.shields.io/badge/macOS-13%2B%20%7C%20Universal-1d1d1f?style=flat-square&logo=apple&logoColor=white)](https://github.com/illusionaries/OmniHistory/releases/latest)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![Downloads](https://img.shields.io/github/downloads/illusionaries/OmniHistory/total?style=flat-square&color=34c759)](https://github.com/illusionaries/OmniHistory/releases)

</div>

---

A lightweight native macOS background utility that indexes recent history from **code editors**, **AI coding agents**, and **SSH hosts** directly into **Apple Spotlight** using **Core Spotlight (`CSSearchableIndex`)**.

Search anything with `⌘ Space` and jump straight back into your workspace, resume an AI agent session in your preferred terminal, or connect to an SSH host.

## Features

- **Native Spotlight Integration**: Uses `CSSearchableIndex.default()` with tiered ranking (Editors `80–100` > SSH Hosts `75–95` > Coding Agents `60–85`), exact-match titles, incremental diff updates (preserving Spotlight engagement learning), click-through `touch`, and short trigger prefixes (`vs`, `vsc`, `zed`, `claude`, `cc`, `codex`, `kimi`, `kc`, `oc`, `agy`, `pi`, `omp`, `ssh`).
- **Full Login-Shell PATH Detection**: Automatically resolves your login-shell `PATH` (Homebrew, `~/.local/bin`, `~/.bun/bin`, nvm, cargo, etc.) to accurately detect CLI agents. When local history exists without an installed binary, items remain searchable with an explicit `[App/CLI Missing]` badge.
- **Preferred Terminal Launcher (New Tab or New Window)**: Auto-detects Ghostty, kitty, iTerm2, WezTerm, Warp, Alacritty, and Terminal.app. Supports opening sessions in a **New Tab** (Ghostty native AppleScript, iTerm2, kitty remote control, WezTerm CLI, Terminal.app) or a **New Window**.
- **Ultra-Lightweight Background Daemon (~3–5 MB) & Native Settings**: Runs as a headless watcher daemon in the background (spawning ephemeral sync workers while the Settings GUI exits when closed), paired with a native SwiftUI sidebar Settings window (with Liquid Glass chrome on macOS 26+) to inspect live daemon status, start/stop background indexing, toggle sources, browse & search indexed entries per source, adjust per-source limits, choose your preferred terminal & open mode, switch UI languages live, and configure Launch at Login (`SMAppService`).
- **Multilingual Support**: Ships with native macOS `.lproj` localizations (`en`, `zh-Hans`, `zh-Hant`, `ja`) with live in-app language switching plus bilingual Spotlight search keywords.
- **Extensible `HistoryProvider` Protocol**: Clean protocol-oriented architecture ready for new editors, agents, or any local history source.

## Supported Sources

### Editors
- **VS Code Family**: Visual Studio Code, Cursor, VS Code Insiders, Windsurf, Antigravity IDE, VSCodium
- **Zed**: Zed, Zed Preview (local single/multi-root & Remote SSH)
- **Xcode**: DerivedData + SharedFileList recent projects
- **JetBrains**: IntelliJ IDEA, PyCharm, WebStorm, GoLand, CLion, RustRover

### Coding Agents
- **Antigravity (`agy`)**: `~/.gemini/antigravity-cli/conversation_summaries.db` → `agy --conversation <id>`
- **OpenCode (`opencode`)**: `~/.local/share/opencode/opencode.db` → `opencode -s <id>`
- **Claude Code (`claude`)**: `~/.claude/projects/*/*.jsonl` → `claude --resume <id>`
- **Codex (`codex`)**: `~/.codex/state_*.sqlite` & `session_index.jsonl` → `codex resume <id>`
- **Kimi Code (`kimi`)**: `~/.kimi-code/session_index.jsonl` & `sessions/*/*/state.json` → `kimi-code://sessions/<id>` (Desktop) or `kimi --session <id>` (CLI)
- **OMP (`omp`)**: `~/.omp/agent/sessions/*/*.jsonl` & `history.db` → `omp --resume=<id>`
- **Pi (`pi`)**: `~/.pi/agent/sessions/*/*.jsonl` → `pi --session <id>`

### Current Limitations
- **dsh**: Disabled by default for now because direct session resume via CLI is not reliably supported yet. It remains listed under *Current Limitations* in Settings and will be enabled once upstream session-resume support is available.

### SSH Hosts
- **SSH Config**: `~/.ssh/config` (including `Include` directives, filtering wildcards) → `ssh <alias>`

## Install

Download the latest Universal (`arm64` + `x86_64`) build from [GitHub Releases](https://github.com/illusionaries/OmniHistory/releases/latest), unzip `OmniHistory.app`, move it to `/Applications`, and launch it.

### Build from Source

```bash
# Run unit tests
swift test

# Build Universal .app bundle into ./dist/OmniHistory.app
./scripts/build-app.sh --universal

# Build, install to ~/Applications/OmniHistory.app, and register with LaunchServices
./scripts/build-app.sh --install

# Launch
open ~/Applications/OmniHistory.app
```

## Diagnostics

```bash
# Dump all detected sources, terminals, and sample recent items
~/Applications/OmniHistory.app/Contents/MacOS/OmniHistory --dump

# Query CoreSpotlight entries indexed by OmniHistory
~/Applications/OmniHistory.app/Contents/MacOS/OmniHistory --query "vlsi"
```

## Credits & Trademarks

- Bundled AI brand icon assets for **Antigravity**, **Claude**, **Codex (OpenAI)**, **dsh (DeepSeek)**, and **Kimi** are sourced from [LobeHub Icons (`@lobehub/icons`)](https://github.com/lobehub/lobe-hub) (MIT License).
- The **OpenCode** icon is sourced from [opencode.ai](https://opencode.ai) ([anomalyco/opencode](https://github.com/anomalyco/opencode)).
- The **Pi** icon is sourced from [earendil-works/pi](https://github.com/earendil-works/pi).
- The **OMP (Oh-My-Pi)** icon is sourced from [can1357/oh-my-pi](https://github.com/can1357/oh-my-pi).
- Desktop editor icons (Visual Studio Code, Cursor, Zed, Xcode, JetBrains IDEs, etc.) and the macOS Terminal icon for SSH hosts are read dynamically from the locally installed applications on your Mac at runtime and are not redistributed in this repository.
- All product names, logos, and brands are the property of their respective owners (Apple, Anthropic, OpenAI, Google, DeepSeek, Moonshot AI, Anomaly/OpenCode, Microsoft, Zed Industries, JetBrains, etc.). OmniHistory is an independent community utility and is not affiliated with or endorsed by any of them.
