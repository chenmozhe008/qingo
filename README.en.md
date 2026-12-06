<div align="center">

<img src="docs/images/icon.png" width="116" alt="Qingo icon">

# Qingo (小清)

**A free, open-source, calm Mac disk cleaner**

Native SwiftUI design · Clears rebuildable caches safely while protecting your chats, editing projects, and code

[⬇️ Download Latest Release](https://github.com/chenmozhe008/qingo/releases/latest) &nbsp;·&nbsp; [Changelog](CHANGELOG.md) &nbsp;·&nbsp; [简体中文](README.md)

![License: MIT](https://img.shields.io/badge/license-MIT-blue)
![Platform](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-orange?logo=swift)

<br>

<img src="docs/images/overview-light.png" alt="Qingo Quick Clean" width="900">

</div>

> **Language note:** the app interface is currently in Simplified Chinese.

---

## Why Qingo?

- **Free & open source (MIT)**: no subscriptions, no ads, no background bloat. Every cleanup rule is readable in source code.
- **Safety first**: rebuildable caches are separated from personal data; items move to the Trash with undo support, and chats, editing projects, code repos, and credentials are protected at the code level.
- **Built for everyday users, creators, and developers**:
  - **Quick Clean**: clears safe everyday caches in seconds.
  - **Deep Check**: maps where your space went, including runtime Swap bloat with one-click Mac restart suggestions.
  - **App Space**: organizes WeChat, Feishu, Jianying/CapCut, DaVinci Resolve, Adobe, and dev/AI apps per app—directly cleaning render/media caches (`CacheClip`, `Render Files`, Adobe Media Cache) while keeping projects and collapsing personal chat histories by default.
  - **3 Dedicated Tools**: Space Lens, Large Files & Duplicates (Quick Look + live Finder sync), and App Manager.
  - **Optional MCP Agent Support**: copy the universal MCP config in Settings to let Codex, Claude Code, Antigravity, WorkBuddy, or other MCP agents diagnose disk space or clear safe caches automatically.

<p align="center">
  <img src="docs/images/deep-check.png" alt="Qingo Deep Check" width="900">
</p>

<p align="center">
  <img src="docs/images/app-space.png" alt="Qingo App Space Cleanup" width="900">
</p>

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

## License

[MIT](LICENSE) © 沉默者之二 · [Issues](https://github.com/chenmozhe008/qingo/issues)
