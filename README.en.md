<div align="center">

<img src="docs/images/icon.png" width="116" alt="Qingo icon">

# Qingo (小清)

**A free, open-source, powerful Mac disk cleaner**

Native SwiftUI design · Deeply cleans app, video-editing, and developer caches while safely protecting chats, projects, and personal data; built-in MCP support for Agent tools

[⬇️ Download Latest Release](https://github.com/chenmozhe008/qingo/releases/latest) &nbsp;·&nbsp; [Changelog](CHANGELOG.md) &nbsp;·&nbsp; [简体中文](README.md)

![License: MIT](https://img.shields.io/badge/license-MIT-blue)
![Platform](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-orange?logo=swift)

<br>

<img src="docs/images/overview-light.png" alt="Qingo Quick Clean" width="900">

</div>

> **Language note:** the app UI is currently in Simplified Chinese.

---

## Why Use Qingo?

1. **No pricey subscriptions, no risky cracked apps**: Commercial Mac cleaners cost a lot every year, and running cracked apps across your personal files is a security risk. Qingo is **100% free and MIT open source**—every rule is inspectable in code.
2. **Powerful cleanup with strict safety**: Directly reclaims gigabytes from video-editing render caches, Electron app caches, developer package caches, old Xcode simulators, stale updaters, and runtime Swap bloat—while moving items to the Trash with undo support and hard-protecting chats, editing projects, code repos, and personal data.
3. **Built for modern Agent workflows**: Clean native SwiftUI interface plus a built-in stdio MCP server (`qingo-mcp`) that connects with **Codex, Claude Code, Antigravity, WorkBuddy**, and other MCP-compatible Agent tools.

---

## Overview

### 1. Quick Clean & Deep Check
- **Quick Clean** reclaims safe everyday browser and app caches in seconds.
- **Deep Check** maps your entire disk into intuitive categories, breaks down real free space vs. purgeable vs. runtime Swap, and suggests one-click Mac restart when Swap is bloated after long uptime.

<p align="center">
  <img src="docs/images/deep-check.png" alt="Qingo Deep Check" width="900">
</p>

### 2. App Space Cleanup (Per-App Organization)
- **Video Editing**: directly cleans **DaVinci Resolve** (`CacheClip`, `OptimizedMedia`, `ProxyMedia`), **Final Cut Pro** (`Render Files`), **Adobe** (`Common/Media Cache Files`, `Peak Files`, `Team Projects Cache`, After Effects disk cache), and **Jianying / CapCut** caches without touching projects or source footage.
- **Apps & Developer Tools**: detects dynamic Electron app leaf caches (protecting cookies & local storage), Xcode DeviceSupport & 90-day unused simulators, old Playwright browsers (keeps newest), Homebrew / pnpm / npm / uv / pip / Yarn / Bun / SwiftPM / CocoaPods / Go / Conda / Gradle caches, >7-day stale app updaters, and finished or idle AI coding temporary worktrees (Claude Code / Codex) with fail-closed guards.
- **Personal Data Protection**: WeChat / WeCom / Feishu chat records stay locked; Codex monthly chat histories are collapsed and unselected by default.

<p align="center">
  <img src="docs/images/app-space.png" alt="Qingo App Space Cleanup" width="900">
</p>

### 3. Dedicated Tools & Agent Integration
- **Space Lens** (directory-level Space Changes diff + per-folder purpose & safety explanations), **Large Files & Duplicates** (Quick Look + live Finder deletion sync), and **App Manager** (full uninstall, leftovers, and grouped LaunchAgents separating orphaned entries, apps, and local scripts).
- **Agent Tools (MCP)**: copy the universal MCP config in Settings to let your Agent check disk health, preview selected caches (MCP removal is off by default and requires opt-in plus an explicit mode and dry_run: false), or list large items for human review.

## Download & Build

Requires **macOS 14 Sonoma+** and **Apple Silicon (M1 or newer)**.

- Download the latest `Qingo-<version>.zip` from [Releases](https://github.com/chenmozhe008/qingo/releases/latest), unzip, and drag **小清.app** into `/Applications`.
- First launch (not Apple-notarized): open **System Settings → Privacy & Security → Open Anyway**, or run:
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

## Feedback & License

- Feedback & bug reports: [GitHub Issues](https://github.com/chenmozhe008/qingo/issues)
- Changelog: [CHANGELOG.md](CHANGELOG.md)
- License: [MIT](LICENSE) © 沉默者之二
