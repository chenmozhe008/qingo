<div align="center">

<img src="docs/images/icon.png" width="128" alt="Qingo icon">

# Qingo (小清)

**Free, Open-Source Mac Disk Cleaner · Native Apple Simplicity × Deep Pro Cleanup × Built-in MCP Agent Support**

Built for everyday Mac users, video editors, and developers. Quick Clean reclaims safe everyday caches in seconds; Deep Clean directly handles **DaVinci Resolve, Final Cut Pro, Adobe Media Cache, CapCut/Jianying, dynamic Electron app caches, Xcode DeviceSupport & simulators, and dev package caches**, while strictly protecting chat history, editing projects, code repos, and personal conversations. Includes a built-in stdio **MCP server (`qingo-mcp`)** for **Codex, Claude Code, Antigravity, WorkBuddy**, and any MCP-compatible agent.

[简体中文](README.md) | English

![License: MIT](https://img.shields.io/badge/license-MIT-blue)
![Platform](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-orange?logo=swift)
![MCP Ready](https://img.shields.io/badge/MCP-Agent%20Ready-108f78)

</div>

> **Language note:** the app UI is currently in Simplified Chinese.

---

## Key Highlights

- **Apple-style Simplicity & Progressive Disclosure**:
  - **Quick Clean**: clears 100% safe rebuildable caches in seconds.
  - **Deep Check**: organizes space into 4 intuitive categories (*App Space*, *Large Files & Duplicates*, *System & Pro Tools*, *Leftovers & Stale Updaters*), hiding developer/pro tools automatically when not installed.
  - **3 Dedicated Tools**: **Space Lens**, **Large Files & Duplicates** (with Quick Look preview and live Finder deletion sync), and **App Manager** (full uninstall + leftovers).
  - **Unified Settings (`⌘,`) & Runtime Swap Diagnostics**: manage appearance, low-space alerts, auto-updates, permissions, and MCP config in one clean view; flags bloated runtime Swap after long uptime with one-click Mac restart.
- **Deep Pro Cleanup Engine**:
  - **Dynamic Electron / Chromium Leaf Caches**: automatically detects rebuildable `Cache / Code Cache / GPUCache / DawnCache / Service Worker/CacheStorage` across Electron apps without touching `Local Storage`, `IndexedDB`, or cookies.
  - **Video Editing Render Caches**: directly cleans **DaVinci Resolve** (`CacheClip`, `OptimizedMedia`, `ProxyMedia`), **Final Cut Pro** (`Render Files`), **Adobe** (`Common/Media Cache Files`, `Peak Files`, `Team Projects Cache`, After Effects disk cache), and **Jianying / CapCut** caches—never touching project libraries or source footage.
  - **Developer & AI Tooling**: cleans **Xcode** (`DerivedData`, `Previews`, `iOS/watchOS DeviceSupport`, `CoreSimulator/Caches`, 90-day unused simulators), **Playwright** older browsers (keeps newest), **SwiftPM / CocoaPods / Homebrew / pnpm / npm / uv / pip / Yarn / Bun / Go / Conda / Gradle**, orphan AI project logs, and >7-day stale app updaters. **Codex** monthly chat history is collapsed and unselected by default.
- **Built-in Universal MCP Server (`qingo-mcp`)**:
  - Copy the universal MCP JSON config from **Settings → Agent Tools (MCP)** to connect **Codex, Claude Code, Antigravity, WorkBuddy**, or any MCP agent.
  - Exposes `get_disk_health`, `run_safe_autoclean` (`quick`/`deep`, with `dry_run`), `scan_human_review_items`, `scan_ai_space`, and `open_qingo` (`qingo://open?page=...`), while hard-enforcing `SafetyPolicy` redlines in Swift.

## Download & Build

Requires **macOS 14 Sonoma+** and **Apple Silicon (M1 or newer)**.

- Download the latest `Qingo-<version>.zip` from [Releases](https://github.com/chenmozhe008/qingo/releases/latest), unzip, and drag **小清.app** to `/Applications`.
- If macOS Gatekeeper warns on first launch (open-source, not Apple-notarized):
  ```sh
  xattr -dr com.apple.quarantine /Applications/小清.app
  ```
- Build from source:
  ```sh
  git clone https://github.com/chenmozhe008/qingo.git
  cd qingo
  ./script/build_and_run.sh --package
  ./script/test.sh
  ```

## License

[MIT](LICENSE) © 沉默者之二 · [CHANGELOG](CHANGELOG.md)
