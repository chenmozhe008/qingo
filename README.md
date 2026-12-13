<div align="center">

<img src="docs/images/icon.png" width="116" alt="小清图标">

# 小清（Qingo）

**免费开源、清理功能强大的 Mac 磁盘清理工具**

原生 SwiftUI 极简设计 · 深度清理应用缓存、影视渲染缓存与开发垃圾，安全保护聊天记录、工程文件与个人数据；支持接入 Agent 工具

[⬇️ 下载最新正式版](https://github.com/chenmozhe008/qingo/releases/latest) &nbsp;·&nbsp; [更新记录](CHANGELOG.md) &nbsp;·&nbsp; [English](README.en.md)

![License: MIT](https://img.shields.io/badge/license-MIT-blue)
![Platform](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-orange?logo=swift)

<br>

<img src="docs/images/overview-light.png" alt="小清快速清理界面" width="900">

</div>

---

## 为什么使用小清？

1. **好用的商业软件贵，破解版扫描全盘又不安全**：主流商业 Mac 清理工具动辄一年数百元；用来源不明的破解版去扫描整台电脑的私人目录和文件，存在明显安全隐患。小清**完全免费、MIT 开源**，所有清理规则都在代码中公开可查，不上传任何本机文件信息。
2. **清理力度强，但绝不误删重要数据**：真正吃掉几十 GB 空间的，往往是影视剪辑渲染缓存、Electron 应用缓存、开发包缓存、旧模拟器、过期更新包，以及长时间未重启占用的虚拟内存（Swap）。小清按软件精细区分「可重建缓存」与「个人数据」，优先移至废纸篓并支持撤销，安全保护聊天记录、剪辑工程、代码仓库与历史对话。
3. **界面清爽顺手，紧跟 AI 时代**：传统清理软件往往界面繁杂、功能更新慢，停留在纯手动操作。小清采用原生 SwiftUI 极简设计，轻重功能分离；同时内置标准 MCP 服务，支持接入 **Codex、Claude Code、Antigravity、WorkBuddy** 等 Agent 工具，把磁盘清理融入你的自动化工作流。

---

## 软件介绍

### 1. 日常「快速清理」与「深度体检」
- **快速清理**：日常 3–5 秒扫出浏览器、应用与系统产生的可重建安全缓存，一键立即释放，不影响账号登录和个人文件。
- **深度体检**：全盘梳理空间去向，按清晰易懂的分类展示大户；直观拆分「真实可用 / 系统可清除 / 运行态虚拟内存（Swap）」，当长期未重启导致虚拟内存占用过大时，支持二次确认**一键重启 Mac 释放**。

<p align="center">
  <img src="docs/images/deep-check.png" alt="小清深度体检界面" width="900">
</p>

### 2. 「应用空间清理」：按软件归类，深入清理影视、社交与开发大户
所有常用软件统一按软件归类，缓存与个人数据严格分层：
- **影视剪辑缓存直接清理**：支持达芬奇（`CacheClip / OptimizedMedia / ProxyMedia`）、Final Cut Pro（`Render Files`）、Adobe 公共媒体与 After Effects 磁盘缓存、剪映 / CapCut 缓存，安全保护工程数据库、草稿与原始素材。
- **常用软件与开发工具全覆盖**：自动识别常见 Electron 应用纯缓存（保护登录态与本地数据库）、Xcode 旧模拟器与调试符号、Playwright 旧版浏览器（自动保留最新版）、Homebrew / pnpm / npm / uv / pip / Yarn / Bun / SwiftPM / CocoaPods / Go / Conda / Gradle 等包缓存，以及超过 7 天未安装的过期更新包；并支持安全清理 Claude Code / Codex 等 AI 编程工具留下的已完成或闲置临时工作副本。
- **聊天记录与历史对话安全保护**：微信、企业微信、飞书聊天记录锁定保护，仅清外围缓存并提供软件内瘦身入口；Codex 等历史对话记录默认折叠且不选中，防止误删。

<p align="center">
  <img src="docs/images/app-space.png" alt="小清应用空间清理界面" width="900">
</p>

### 3. 三大独立工具与 Agent 接入
- **空间透视**：可视化钻取内置盘与外接硬盘目录，快速定位占空间的大文件夹；支持**目录级空间变化对比**（自动标出暴涨子项）与**逐项用途/清理风险说明**。
- **大文件与重复项**：按体积筛选大文件、旧安装包与重复文件，支持空格快速预览；在访达中手动删除后，列表实时同步更新。
- **应用管理**：彻底卸载不需要的软件及其关联残留，独立清理已卸载软件留下的残余文件，并按异常残留、第三方应用与本机脚本分层管理开机自启项。
- **Agent 工具接入（MCP）**：在「设置 → Agent 工具接入（MCP）」一键复制通用配置，即可接入 Codex、Claude Code、Antigravity、WorkBuddy 等 Agent 工具，支持诊断磁盘健康、预览指定缓存（实际清理默认关闭；开启后须明确指定 quick 或 deep 和 dry_run: false）以及汇总需要人工确认的大户清单。
- **应用内自动更新**：新版本发布后自动提醒，支持在软件内一键下载、校验并重启完成更新。

### 4. 与常见商业清理工具对比

| 特性 | 常见商业清理工具 | 小清（Qingo） |
|---|---|---|
| **价格与开源** | 订阅或买断付费，闭源；破解版有安全风险 | **完全免费，MIT 开源**，清理规则源码公开可查 |
| **安全与恢复** | 多数直接永久删除 | **优先移至废纸篓，支持撤销**，绝不自动清空废纸篓 |
| **影视与开发清理** | 以通用缓存为主 | 直接清理达芬奇/FCP/Adobe/剪映缓存、Xcode 与全语言包缓存 |
| **聊天与历史保护** | 容易混为一谈 | 微信/飞书聊天记录锁定保护，历史对话默认折叠不选 |
| **运行态空间诊断** | 较少区分虚拟内存占用 | 拆解真实可用与虚拟内存 Swap，支持一键重启 Mac 释放 |
| **Agent 工具接入** | 暂不支持 | 内置标准 MCP 服务，一键配置接入各类 Agent 工具 |

---

## 下载与安装

系统要求：**macOS 14 Sonoma 及以上**，**Apple 芯片（M1 及更新）**。

1. 前往 [Releases](https://github.com/chenmozhe008/qingo/releases/latest) 下载最新的 `Qingo-<版本>.zip`，解压后将「小清」拖入「应用程序」文件夹。
2. 首次打开若系统提示「无法验证开发者」（免费开源软件暂未购买 Apple 开发者公证）：打开「系统设置 → 隐私与安全性」点击「仍要打开」，或在终端运行一次：
   ```sh
   xattr -dr com.apple.quarantine /Applications/小清.app
   ```
3. 如需完整查看微信、飞书等受系统保护目录的空间占用，可在「系统设置 → 隐私与安全性 → 完全磁盘访问」中开启「小清」。

---

## 安全底线

- 扫描严格只读，不跟随符号链接、不跨卷操作。
- 所有清理规则受 [`Sources/Qingo/SafetyPolicy.swift`](Sources/Qingo/SafetyPolicy.swift) 代码层硬保护：个人文档、照片库、代码仓库、凭据目录（`.ssh` / `.aws`）、微信/飞书聊天数据库、剪辑工程与原始素材绝不触碰。
- 除检查 GitHub Releases 更新外，不主动联网、无广告、不上传任何本机数据。

---

## 从源代码构建

```sh
git clone https://github.com/chenmozhe008/qingo.git
cd qingo
./script/build_and_run.sh --package   # 编译生成 dist/小清.app
./script/test.sh                      # 运行全部单元测试
./script/package_release.sh           # 生成签名发布包
```

## 反馈与许可证

- 问题反馈与功能建议：[GitHub Issues](https://github.com/chenmozhe008/qingo/issues)
- 版本历史：[CHANGELOG.md](CHANGELOG.md)
- 开源协议：[MIT](LICENSE) © 沉默者之二
