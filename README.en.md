<div align="center">

<img src="docs/images/icon.png" width="116" alt="Qingo icon">

# Qingo (小清)

**A free, open-source, powerful Mac disk cleaner**

See where space went, review large files and manage rebuildable caches. Local MCP support is optional.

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

## Overview

### 1. Quick Clean & Deep Check
- Check common app caches or review larger folders and files. Available space, system-purgeable space and swap are reported separately.
- Moving files to Trash does not immediately free storage. Directly removed caches bypass Trash and cannot be restored.

<p align="center">
  <img src="docs/images/deep-check.png" alt="Qingo Deep Check" width="900">
</p>

### 2. Review storage by app
- Final Cut Pro and DaVinci Resolve library and render media are shown for review, not cleanup. Some Adobe shared media caches can be cleaned independently.
- Qingo checks common developer caches. Standalone Swift module caches may be moved to Trash only if they are in local temporary storage, have been idle for at least 14 days and pass content and usage checks. Qingo does not clean Xcode DerivedData wholesale.
- Manage chat records in their original apps. The MCP cleanup tool does not delete chat histories or models.

<p align="center">
  <img src="docs/images/app-space.png" alt="Qingo App Space Cleanup" width="900">
</p>

### 3. Space Lens, files and apps
Inspect changes in folder sizes, preview large and duplicate files, and review related files before uninstalling an app. Support files and preferences are kept by default.

### 4. Optional local MCP integration
1. Open **设置 → Agent 助手（MCP）** and click **复制配置指令**. Give the instruction to a trusted local stdio MCP client. Merge the new entry without overwriting existing settings. Codex CLI configuration was tested in isolation. For Claude Code or other clients, check their local MCP instructions.
2. Start with a disk check or a preview. No Full Disk Access is required to connect, but results depend on permissions. Review your client’s privacy settings before sharing paths or storage details.
3. Actual cache removal is off by default. Turning on **允许助手清理缓存** allows all connected assistants to directly remove specified caches without additional confirmation in Qingo. **Direct removal bypasses Trash and cannot be undone.**

`run_safe_autoclean` previews by default. Only after an explicit user request and opt-in, specify `mode: quick` or `mode: deep` and `dry_run: false`. Deep mode adds selected Adobe, pip and npm caches. Arbitrary paths are not accepted. See the [allowlist](Sources/Qingo/AutoCleanCLI.swift).

## Download & Build

Requires **macOS 14 Sonoma+** and **Apple Silicon (M1 or newer)**.

- Download the latest `Qingo-<version>.zip` from [Releases](https://github.com/chenmozhe008/qingo/releases/latest), unzip, and drag **小清.app** into `/Applications`.
- Releases use the project's fixed self-signed certificate, not Apple notarization. Verify the source and SHA-256 first. If macOS displays a developer warning, review it in System Settings → Privacy & Security.
- In-app installation requires matching release metadata, a unique archive and a valid SHA-256.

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
