<div align="center">

<img src="docs/images/icon.png" width="116" alt="小清图标">

# 小清（Qingo）

**免费开源、清理功能强大的 Mac 磁盘清理工具**

查清磁盘空间花在哪，整理可重建的应用和开发缓存。可以直接使用，也可以连接本机助手。

[⬇️ 下载最新正式版](https://github.com/chenmozhe008/qingo/releases/latest) &nbsp;·&nbsp; [更新记录](CHANGELOG.md) &nbsp;·&nbsp; [English](README.en.md)

![License: MIT](https://img.shields.io/badge/license-MIT-blue)
![Platform](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-orange?logo=swift)

<br>

<img src="docs/images/overview-light.png" alt="小清快速清理界面" width="900">

</div>

---

## 先看空间去了哪里

- 想快速腾空间，可以先检查常用软件的缓存；需要定位大文件或工程占用，再用深度体检。
- 小清区分可重建缓存、个人资料和需要复核的项目。移到废纸篓不等于已经释放磁盘空间。标为直接清理的缓存不会进入废纸篓，无法撤销。
- 小清免费，采用 MIT 开源许可。无需接入 AI 助手即可使用。

## 软件介绍

### 1. 日常「快速清理」与「深度体检」
- **快速清理**：检查浏览器、应用和系统中的常见缓存。正在使用或无法安全处理的项目会跳过。
- **深度体检**：查看不同类别的占用，区分可用空间、系统可清除空间和交换空间。扫描范围取决于权限。

<p align="center">
  <img src="docs/images/deep-check.png" alt="小清深度体检界面" width="900">
</p>

### 2. 按应用查看占用

- **影视剪辑**：Final Cut Pro 和 DaVinci Resolve 的资源库与渲染媒体只显示占用，不加入清理。部分 Adobe 公共媒体缓存可以单独处理。
- **开发工具**：识别常用包缓存和独立的 Swift 模块缓存。后者仅在本机临时区、静置至少 14 天且能核实内容和使用状态时才可移到废纸篓。不会整批清理 Xcode 的 DerivedData。
- **聊天与历史记录**：微信、飞书等聊天数据请在原应用里管理。AI 助手可汇总需要你复核的项目，不能用小清的 MCP 清理接口直接删除对话或模型。

<p align="center">
  <img src="docs/images/app-space.png" alt="小清应用空间清理界面" width="900">
</p>

### 3. 文件整理与应用管理

- **空间透镜**：查看文件夹大小和变化，定位占用增长；重要目录和已忽略内容受保护。
- **大文件与重复项**：按大小筛选文件，先预览再决定是否处理。
- **应用管理**：卸载前核对关联内容。应用支持文件与偏好设置默认保留，混在同一目录里的其他应用、个人文件不随目录移走。

### 4. 连接 Agent 助手（可选）

1. 在「设置 → Agent 助手（MCP）」点击「复制配置指令」，发给信任的、支持本机 MCP（stdio）的助手。让它合并配置，不要覆盖已有条目。Codex CLI 已用隔离配置验证；Claude Code 等请按客户端的本机 MCP 说明接入。
2. 试着说「查一下可用空间」「看看 AI 缓存占了多少」或「先预览可清项」。接入本身不需要完全磁盘访问；未授权目录的结果可能不完整。接入前请了解助手如何处理工具返回的路径和占用信息。
3. 如需直接清理，在同一页开启「允许助手清理缓存」，再说「帮我清理安全缓存」。该开关默认关闭，对所有已连接的助手生效。开启后小清不再逐次询问，**直接删除的缓存不进废纸篓，无法撤销**。随时可在同一处关闭。

`run_safe_autoclean` 默认预览。实际执行要求用户明确指示、开启权限、指定范围并传 `dry_run: false`。快速模式（`quick`）限部分应用的可重建缓存；深度模式（`deep`）另含指定的 Adobe、pip 和 npm 缓存。不能指定任意路径。跳过项与原因会列在结果中。

---

## 下载与安装

系统要求：**macOS 14 Sonoma 及以上**，**Apple 芯片（M1 及更新）**。

1. 前往 [Releases](https://github.com/chenmozhe008/qingo/releases/latest) 下载最新的 `Qingo-<版本>.zip`，解压后将「小清」拖入「应用程序」文件夹。
2. 安装包使用项目固定的自签名证书，未经 Apple 公证。请先核对来源和 SHA-256；若首次打开有开发者验证提示，可在「系统设置 → 隐私与安全性」中查看并决定是否打开。

3. 如需完整查看微信、飞书等受系统保护目录的空间占用，可在「系统设置 → 隐私与安全性 → 完全磁盘访问」中开启「小清」。

---

## 关于更新和清理

- 在设置中检查更新。应用内安装前核对官方版本、唯一匹配的安装包和 SHA-256，缺少校验信息时只提供重新检查或打开官方发布页。
- 清理保护规则可查看 [SafetyPolicy.swift](Sources/Qingo/SafetyPolicy.swift)，助手的可清范围见 [AutoCleanCLI.swift](Sources/Qingo/AutoCleanCLI.swift)。不同应用可能在清理后重新生成缓存。

---

## 从源代码构建

```sh
git clone https://github.com/chenmozhe008/qingo.git
cd qingo
./script/build_and_run.sh --package   # 编译生成 dist/小清.app
./script/test.sh                      # 运行全部单元测试
./script/package_release.sh           # 维护者专用：需要正式版本标签和项目签名环境
```

## 反馈与许可证

- 问题反馈与功能建议：[GitHub Issues](https://github.com/chenmozhe008/qingo/issues)
- 版本历史：[CHANGELOG.md](CHANGELOG.md)
- 开源协议：[MIT](LICENSE) © 沉默者之二
