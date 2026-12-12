# OmniHistory

A lightweight native macOS menu bar utility that indexes recent history from **code editors**, **AI coding agents**, and **SSH hosts** directly into **Apple Spotlight** using **Core Spotlight (`CSSearchableIndex`)**.

Search anything with `⌘ Space` and jump straight back into your workspace, resume an AI agent session in your preferred terminal, or connect to an SSH host.

## Features

- **Native Spotlight Integration**: Uses `CSSearchableIndex.default()` with tiered ranking (Editors `80–100` > SSH Hosts `75–95` > Coding Agents `60–85`), exact-match titles, incremental diff updates (preserving Spotlight engagement learning), click-through `touch`, and short trigger prefixes (`vs`, `vsc`, `zed`, `claude`, `cc`, `codex`, `oc`, `agy`, `kimi`, `dsh`, `pi`, `omp`, `ssh`).
- **Full Login-Shell PATH Detection**: Automatically resolves your login-shell `PATH` (Homebrew, `~/.local/bin`, `~/.bun/bin`, nvm, cargo, etc.) to accurately detect CLI agents. When local history exists without an installed binary, items remain searchable with an explicit `[App/CLI Missing]` badge.
- **Preferred Terminal Launcher (New Tab or New Window)**: Auto-detects Ghostty, kitty, iTerm2, WezTerm, Warp, Alacritty, and Terminal.app. Supports opening sessions in a **New Tab** (Ghostty native AppleScript, iTerm2, kitty remote control, WezTerm CLI, Terminal.app) or a **New Window**.
- **Minimal Menu Bar + Native Settings Window (`⌘,`)**: Clean menu bar summary with a macOS-native sidebar Settings window to toggle sources, adjust limits, choose your preferred terminal & open mode, and configure Launch at Login (`SMAppService`).
- **Multilingual Support**: Ships with native macOS `.lproj` localizations (`en`, `zh-Hans`, `zh-Hant`, `ja`) plus bilingual Spotlight search keywords.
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
- **OMP (`omp`)**: `~/.omp/agent/sessions/*/*.jsonl` & `history.db` → `omp --resume=<id>`
- **Pi (`pi`)**: `~/.pi/agent/sessions/*/*.jsonl` → `pi --session <id>`

### Current Limitations
- **Kimi Code** and **dsh**: Disabled by default for now because direct session resume via deep link / CLI is not reliably supported yet. Both remain listed under *Current Limitations* in Settings and will be enabled once upstream session-resume support is available.

### SSH Hosts
- **SSH Config**: `~/.ssh/config` (including `Include` directives, filtering wildcards) → `ssh <alias>`

## Build & Install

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
