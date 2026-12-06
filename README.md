<div align="center">

<img src="docs/images/icon.png" width="128" alt="小清图标">

# 小清（Qingo）

**开源免费的 macOS 磁盘清理工具 · Apple 原生大众体验 × 超越付费软件的清理力 × 内置通用 Agent（MCP）能力**

面向所有 Mac 用户、影视创作者与开发者：日常「快速清理」几秒极简释放；深度清理直接接管 **达芬奇 / Final Cut Pro / Adobe / 剪映 / Electron 全家桶 / Xcode / 全语言包缓存 / 过期更新包**，同时死守微信聊天记录、剪辑工程、代码仓库与历史对话安全；内置标准 **MCP 服务**，支持 **Codex、Claude Code、Antigravity、WorkBuddy** 等任意 Agent 工具。

简体中文 | [English](README.en.md)

![License: MIT](https://img.shields.io/badge/license-MIT-blue)
![Platform](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-orange?logo=swift)
![MCP Ready](https://img.shields.io/badge/MCP-Agent%20Ready-108f78)

</div>

---

## 为什么选择小清？

| 维度 | 传统付费清理工具（CleanMyMac / BuhoCleaner 等） | 小清（Qingo v1.26+） |
|---|---|---|
| **价格与开源** | 订阅或买断付费、闭源 | **完全免费、MIT 开源**，每条清理规则都在源码中公开可查 |
| **安全与恢复** | 多数直接永久删除 | **优先移至废纸篓，支持一键撤销**；聊天记录、工程与代码写死保护 |
| **日常与深度分离** | 容易混为一谈或满屏专业术语 | **快速清理**极简秒清；**深度体检**按大众 4 分类自适应呈现，没装专业软件绝不打扰 |
| **影视与开发大户** | 仅扫通用应用缓存或浅层目录 | **直接接管**达芬奇 `CacheClip`、FCP `Render Files`、Adobe 媒体缓存、Xcode 调试符号与全语言包缓存 |
| **个人历史保护** | 易误把对话/工作区当缓存清掉 | 按软件严格分层：**Codex 等历史对话默认折叠不选中**，需手动展开才处理 |
| **AI Agent 联动** | 无原生 Agent 协议支持 | **内置本地 `qingo-mcp`**，一句话让 Codex / Claude Code / Antigravity / WorkBuddy 自动清缓存 |

---

## 核心功能亮点

### 1. Apple 原生极简体验：轻重分离，大众开箱即用
- **快速清理（日常 90% 场景）**：3–5 秒扫出 100% 可安全重建的常规缓存，点击即可释放，零心智负担。
- **深度体检（全盘空间诊断）**：按大众一眼懂的 4 大分类组织——**应用空间清理**、**大文件与重复项**、**系统与专业工具**（仅本机已安装时出现）、**已卸载残留与旧更新**。
- **三大独立实用工具**：侧边栏常驻 **空间透视**（可视化钻取大目录）、**大文件与重复项**（支持空格快速预览，访达删完实时同步）、**应用管理**（彻底卸载并清理残留）。
- **独立「设置（⌘,）」与运行态诊断**：统一收口外观（浅色/深色/跟随系统）、低空间提醒、自动更新、权限白名单与 Agent 接入；当系统虚拟内存（Swap）长期占用过大时，提醒并支持二次确认**一键重启 Mac 释放**。

### 2. 超越付费软件的清理引擎（动辄释放 10–80 GB）
- **动态 Electron / Chromium 全家桶纯缓存**：自动识别飞书、Notion、Slack、Discord、WorkBuddy、浏览器等应用的 `Cache / Code Cache / GPUCache / DawnCache / Service Worker/CacheStorage` 等可重建叶目录，严禁触碰 `Local Storage / IndexedDB / Cookies` 登录态。
- **影视软件缓存直接接管**：直接识别并清理 **DaVinci Resolve**（`CacheClip / OptimizedMedia / ProxyMedia`）、**Final Cut Pro**（资源库内 `Render Files`）、**Adobe**（`Common/Media Cache Files / Peak Files / Team Projects Cache` & After Effects 磁盘缓存）、**剪映专业版 / CapCut** 扩展缓存，绝不触碰工程数据库、草稿与原始素材。
- **开发者与包管理全覆盖**：覆盖 **Xcode**（`DerivedData / Previews / iOS & watchOS DeviceSupport / CoreSimulator Caches` 及 90 天未使用旧模拟器）、**Playwright**（同引擎保新清旧）、**SwiftPM / CocoaPods / Homebrew / pnpm / npm / uv / pip / Yarn / Bun / Go / Conda / Gradle** 缓存，以及 **Cursor / VS Code / Windsurf / Trae / Qoder / Kiro** 失效工作区与 **Claude Code** 已删项目孤儿日志。
- **高频通讯、云盘与过期更新包**：支持 Telegram 云端媒体缓存、Apple 邮件附件本地副本、Google Drive 离线缓存，以及超过 7 天未安装的 Sparkle / Electron 过期更新包；**微信 / 飞书 / 企业微信** 严格保护聊天记录不删，仅清外围缓存并提供软件内瘦身指引。

### 3. 内置通用 Agent 能力（`qingo-mcp`）：让 AI 帮你自动管磁盘
小清安装包内直接自带本地 stdio MCP 服务（`小清.app/Contents/MacOS/qingo-mcp`），在 **设置 → Agent 工具接入（MCP）** 中一键复制通用配置，即可接入 **Codex、Claude Code、Antigravity、WorkBuddy** 或任意支持 MCP 的 Agent / 自动化中台：
- **安全缓存后台自动清理**：支持 `run_safe_autoclean(mode: "quick" | "deep", dry_run)`，先试跑预览或直接清理 100% 绝对安全的可重建缓存，结果自动写入小清「清理记录」（可在设置中一键开关）。
- **大户清单人工审批**：`scan_human_review_items` 与 `get_disk_health` 只读汇总大文件、重复素材、Codex 历史对话、本地大模型、聊天占用与 Swap 重启建议，绝不自作主张删个人数据。
- **直达界面确认**：支持 `qingo://open?page=quick|deep|ai|clutter|space|apps|settings` 一键拉起小清对应页面由你拍板。

---

## 下载与安装

系统要求：**macOS 14 Sonoma 及以上**，**Apple 芯片（M1 及更新）**。

1. 前往 [Releases](https://github.com/chenmozhe008/qingo/releases/latest) 下载最新的 `Qingo-<版本>.zip`，解压后将「小清」拖入「应用程序」文件夹。
2. 首次打开若提示「无法验证开发者」（小清免费开源，暂未购买 Apple 开发者公证）：打开「系统设置 → 隐私与安全性」点击「仍要打开」，或在终端执行：
   ```sh
   xattr -dr com.apple.quarantine /Applications/小清.app
   ```
3. 如需完整统计微信/飞书等受保护目录占用，可在「系统设置 → 隐私与安全性 → 完全磁盘访问」中开启「小清」。
4. 已安装旧版的用户，打开小清即可自动检测到新版提示，一键下载校验并重启升级。

---

## 从源代码构建

需要 Xcode 或 Swift 6 命令行工具：

```sh
git clone https://github.com/chenmozhe008/qingo.git
cd qingo
./script/build_and_run.sh --package   # 编译生成 dist/小清.app（含 qingo-mcp）
./script/test.sh                      # 运行全部 147 项单元测试
./script/package_release.sh           # 打出签名并剥离调试符号的发布包
```

---

## 安全底线

- 扫描严格只读，不跟随符号链接、不跨卷。
- 所有清理项严格遵循 [`Sources/Qingo/SafetyPolicy.swift`](Sources/Qingo/SafetyPolicy.swift) 单一真源：个人文档、照片库、代码仓库、凭据目录（`.ssh` / `.aws`）、微信/飞书聊天数据库、剪辑工程与原始素材、AI 记忆与历史对话在代码层硬拦截。
- 除纯可重建叶缓存外，绝大多数清理优先移至废纸篓且支持撤销；小清永不自动清空废纸篓。
- 除手动或自动检查 GitHub Releases 更新外，小清不联网、不埋点、不上传任何本机信息。

---

## 反馈与参与

- [GitHub Issues](https://github.com/chenmozhe008/qingo/issues)
- 邮件反馈：`327529709@qq.com`（可在小清「设置 → 关于与更新 → 发邮件反馈」一键附带本机诊断信息发送）
- 完整更新记录见 [CHANGELOG.md](CHANGELOG.md)

## 许可证

[MIT](LICENSE) © 沉默者之二
