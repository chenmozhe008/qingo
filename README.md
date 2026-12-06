<div align="center">

<img src="docs/images/icon.png" width="116" alt="小清图标">

# 小清（Qingo）

**免费开源、安静克制的 Mac 磁盘清理工具**

原生 SwiftUI 极简设计 · 只清能自动重建的缓存，绝不误删你的聊天记录、剪辑工程与代码

[⬇️ 下载最新正式版](https://github.com/chenmozhe008/qingo/releases/latest) &nbsp;·&nbsp; [更新记录](CHANGELOG.md) &nbsp;·&nbsp; [English](README.en.md)

![License: MIT](https://img.shields.io/badge/license-MIT-blue)
![Platform](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-orange?logo=swift)

<br>

<img src="docs/images/overview-light.png" alt="小清快速清理界面" width="900">

</div>

---

## 为什么做「小清」？

用 Mac 的人几乎都遇到过这三个烦心事：

1. **硬盘莫名其妙红了**：256 GB / 512 GB 突然只剩十几 GB，系统设置里只显示一大块「系统数据」，根本不知道是谁占的。
2. **不敢随便点「一键清理」**：怕把微信聊天记录、剪映草稿、达芬奇工程、项目代码或历史对话误删掉。
3. **好用的太贵，免费的太吵**：付费清理软件一年几百块；不少免费工具又满屏广告、后台常驻拖慢电脑。

**小清就是为了解决这三个问题做的**：免费开源、无广告、不常驻后台；把「能放心清的缓存」和「必须保护的个人数据」分得清清楚楚，每一项都写明是什么、为什么能删，且优先移至废纸篓、支持随时撤销。

---

## 界面一览

### 深度体检：一屏看清空间去向
不用在满屏专业术语里翻找。按大众一眼懂的类别梳理全盘占用；当 Mac 长时间未重启导致虚拟内存（Swap）占掉数 GB 空间时，会直接提示并支持一键重启释放。

<p align="center">
  <img src="docs/images/deep-check.png" alt="小清深度体检界面" width="900">
</p>

### 应用空间清理：按软件归类，缓存与个人数据分开
微信、企业微信、飞书、剪映、达芬奇、Adobe、各类开发与 AI 工具统一按软件排好。可重建的渲染/临时缓存勾选即清；聊天记录与工程文件锁定保护，Codex 等历史对话默认折叠且不选中，避免手滑误删。

<p align="center">
  <img src="docs/images/app-space.png" alt="小清应用空间清理界面" width="900">
</p>

---

## 核心功能

- **极简「快速清理」**：日常 3–5 秒扫出浏览器、应用与系统产生的安全缓存，点一下立即释放，不影响账号登录和个人文件。
- **实用工具箱**：侧边栏保留三大高频独立工具——**空间透视**（可视化钻取大目录与外接硬盘）、**大文件与重复项**（支持空格快速预览，访达手动删完后列表实时同步）、**应用管理**（连同残留文件一起卸载干净）。
- **影视与开发大户专项清理**：
  - **影视剪辑**：直接清理达芬奇（`CacheClip / OptimizedMedia / ProxyMedia`）、Final Cut Pro（`Render Files`）、Adobe 公共媒体与 After Effects 磁盘缓存、剪映 / CapCut 缓存，绝不碰工程库、草稿与原素材。
  - **常用软件与开发工具**：自动识别常见 Electron 应用纯缓存（保护登录态与本地数据库）、Xcode 旧模拟器与调试符号、Playwright 旧版测试浏览器（自动保留最新版）、Homebrew / pnpm / npm / uv / pip / Yarn / Bun / SwiftPM / CocoaPods / Go / Conda / Gradle 等包缓存，以及超 7 天未安装的过期软件更新包。
- **运行态空间诊断**：直观拆分「真实可用 / 系统可清除 / 虚拟内存 Swap」，告诉你哪些空间删文件也清不掉、重启一下就能立刻收回。
- **可选的 Agent 工具接入（MCP）**：如果你平时使用 Codex、Claude Code、Antigravity、WorkBuddy 等 Agent 工具，可在「设置」里一键复制通用 MCP 配置，直接让 AI 帮你诊断磁盘或自动清理安全缓存（个人文件与工程在代码层严格保护，也可在设置中随时关闭）。
- **应用内一键更新**：新版本发布后自动提示，软件内一键下载、校验并重启完成升级。

---

## 客观对比

| 特性 | 常见付费清理工具 | 小清（Qingo） |
|---|---|---|
| **价格与开源** | 订阅或买断付费，闭源 | **完全免费，MIT 开源**，清理规则源码公开可查 |
| **删除方式** | 多数直接永久删除 | **优先移至废纸篓**，支持撤销，绝不自动清空废纸篓 |
| **隐私与广告** | 部分含推广或数据统计 | **无广告、无埋点、不上传本机文件信息** |
| **影视与开发支持** | 以通用缓存为主 | 深度区分影视渲染缓存与工程、开发包缓存与代码仓库 |
| **聊天与历史对话** | 容易混为一谈 | 微信/飞书聊天记录锁定保护，历史对话默认折叠不选 |
| **AI 助手联动** | 暂不支持 | 内置本地标准 MCP 服务，一键配置即可接入 |

---

## 下载与安装

系统要求：**macOS 14 Sonoma 及以上**，**Apple 芯片（M1 及更新）**。

1. 前往 [Releases](https://github.com/chenmozhe008/qingo/releases/latest) 下载 `Qingo-<版本>.zip`，双击解压后拖进「应用程序」文件夹。
2. 首次打开若系统提示「无法验证开发者」（免费开源项目未购买 Apple 公证）：在「系统设置 → 隐私与安全性」点击「仍要打开」，或在终端运行一次：
   ```sh
   xattr -dr com.apple.quarantine /Applications/小清.app
   ```
3. 如需完整查看微信、飞书等受保护目录的空间占用，可在「系统设置 → 隐私与安全性 → 完全磁盘访问」中开启「小清」。

---

## 安全底线

- 扫描严格只读，不跟随符号链接，不跨卷误删。
- 所有清理均受 [`Sources/Qingo/SafetyPolicy.swift`](Sources/Qingo/SafetyPolicy.swift) 代码层硬保护：个人文档、照片库、代码仓库、凭据目录（`.ssh` / `.aws`）、微信/飞书聊天数据库、剪辑工程与原始素材绝不删除。
- 除检查 GitHub Releases 更新外，不主动联网、不收集用户隐私。

---

## 从源代码构建

```sh
git clone https://github.com/chenmozhe008/qingo.git
cd qingo
./script/build_and_run.sh --package   # 编译生成 dist/小清.app
./script/test.sh                      # 运行全部单元测试
./script/package_release.sh           # 生成发布压缩包
```

## 反馈与许可证

- 提建议或报 Bug：[GitHub Issues](https://github.com/chenmozhe008/qingo/issues) 或在软件「设置 → 问题反馈」直接发邮件（`327529709@qq.com`）
- 版本历史：[CHANGELOG.md](CHANGELOG.md)
- 开源协议：[MIT](LICENSE) © 沉默者之二
