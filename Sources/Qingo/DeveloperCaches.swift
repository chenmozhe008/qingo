import Foundation

/// Extended developer & toolchain caches beyond basic npm/pip.
/// All paths listed here are regenerable caches or re-downloadable debug symbols.
enum DeveloperCaches {
    struct Entry: Sendable {
        let relativePath: String
        let note: String
        let isHighConfidenceA: Bool
    }

    static let entries: [Entry] = [
        Entry(relativePath: "Library/Developer/Xcode/Previews",
              note: "Xcode SwiftUI 预览缓存，下次打开预览时会自动重建。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Developer/CoreSimulator/Caches",
              note: "iOS 模拟器运行时缓存，下次启动模拟器时自动重建。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Developer/Xcode/iOS DeviceSupport",
              note: "iOS 真机调试符号缓存，连接对应系统版本的设备时会重新生成。",
              isHighConfidenceA: false),
        Entry(relativePath: "Library/Developer/Xcode/watchOS DeviceSupport",
              note: "watchOS 真机调试符号缓存，连接对应设备时会重新生成。",
              isHighConfidenceA: false),
        Entry(relativePath: "Library/Developer/Xcode/tvOS DeviceSupport",
              note: "tvOS 真机调试符号缓存，连接对应设备时会重新生成。",
              isHighConfidenceA: false),
        Entry(relativePath: "Library/Caches/CocoaPods",
              note: "CocoaPods 依赖下载缓存，下次安装时会自动重新下载。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/org.swift.swiftpm",
              note: "Swift Package Manager 包缓存，下次解析依赖时会自动重新下载。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/go-build",
              note: "Go 编译构建缓存，下次编译时自动重建。",
              isHighConfidenceA: true),
        Entry(relativePath: ".gradle/caches",
              note: "Gradle 全局构建与依赖缓存，下次构建时自动重建。",
              isHighConfidenceA: true),
        Entry(relativePath: ".cargo/registry/cache",
              note: "Rust Cargo 包下载缓存，下次构建时自动重新下载。",
              isHighConfidenceA: true),
        Entry(relativePath: ".cache/yarn",
              note: "Yarn 包缓存，下次安装依赖时会自动重新下载。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/Yarn",
              note: "Yarn 包缓存，下次安装依赖时会自动重新下载。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/pip",
              note: "pip Python 包下载缓存，下次安装依赖时会自动重新下载。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/pypoetry",
              note: "Poetry 包缓存，下次安装依赖时会自动重新下载。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/JetBrains",
              note: "JetBrains IDE 索引与编译缓存，下次打开会自动重建。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/Cypress",
              note: "Cypress 自动化测试浏览器缓存，需要时可重新安装。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/deno",
              note: "Deno 运行时与依赖缓存，下次运行时自动重新下载。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/typescript",
              note: "TypeScript 语言服务缓存，下次打开编辑器自动重建。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/composer",
              note: "PHP Composer 包缓存，下次安装时会自动重新下载。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/node-gyp",
              note: "node-gyp 编译头文件缓存，编译原生模块时自动重新下载。",
              isHighConfidenceA: true),
        Entry(relativePath: ".bun/install/cache",
              note: "Bun 包安装缓存，下次安装依赖时会自动重新下载。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Developer/CoreSimulator/Logs",
              note: "iOS 模拟器历史运行日志，清理不影响模拟器系统与数据。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Developer/CoreSimulator/Caches",
              note: "iOS 模拟器运行时与镜像下载缓存，清理不影响现有模拟器。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/org.swift.swiftpm",
              note: "Swift Package Manager 依赖仓库缓存，下次构建自动拉取。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/CocoaPods",
              note: "CocoaPods 依赖包缓存，下次 pod install 自动拉取。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/Yarn",
              note: "Yarn 前端依赖包缓存，下次安装时自动重新下载。",
              isHighConfidenceA: true),
        Entry(relativePath: ".gradle/caches",
              note: "Gradle 构建与依赖缓存，下次编译时自动重新下载。",
              isHighConfidenceA: false),
        Entry(relativePath: "miniconda3/pkgs",
              note: "Miniconda 已下载的 Python 安装包缓存，清理不影响现有虚拟环境。",
              isHighConfidenceA: false),
        Entry(relativePath: "anaconda3/pkgs",
              note: "Anaconda 已下载的包缓存，清理不影响现有虚拟环境。",
              isHighConfidenceA: false),
        Entry(relativePath: "miniforge3/pkgs",
              note: "Miniforge 已下载的包缓存，清理不影响现有虚拟环境。",
              isHighConfidenceA: false),
        Entry(relativePath: ".conda/pkgs",
              note: "Conda 用户级包下载缓存，清理不影响现有环境。",
              isHighConfidenceA: false),
        Entry(relativePath: "go/pkg/mod/cache",
              note: "Go 模块下载缓存，下次编译时自动重新拉取。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Containers/com.apple.mail/Data/Library/Mail Downloads",
              note: "Apple 邮件打开附件时留下的本地副本，删后不影响邮箱里的原附件。",
              isHighConfidenceA: false),
        Entry(relativePath: "Library/Application Support/discord/Cache",
              note: "Discord 媒体与网页缓存，下次打开自动重建。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Application Support/discord/Code Cache",
              note: "Discord 代码编译缓存，下次打开自动重建。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Application Support/Slack/Cache",
              note: "Slack 媒体与网页缓存，不影响聊天记录。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Application Support/Slack/Code Cache",
              note: "Slack 代码编译缓存，下次打开自动重建。",
              isHighConfidenceA: true),
        Entry(relativePath: "Library/Caches/com.microsoft.teams2",
              note: "Microsoft Teams 运行缓存，不影响账号与消息。",
              isHighConfidenceA: true)
    ]

    /// Subfolders explicitly allowed inside the otherwise protected `~/Library/Developer/Xcode` root.
    static let allowedXcodeSubfolders: [String] = [
        // DerivedData may include local DocC archives and editable package checkouts. Keep the whole tree protected.
        "Previews",
        "iOS DeviceSupport",
        "watchOS DeviceSupport",
        "tvOS DeviceSupport"
    ]

    static func locations(home: URL) -> [URL] {
        entries.map { home.appending(path: $0.relativePath) }
    }

    static func match(for url: URL, home: URL) -> Entry? {
        let path = CanonicalPath.url(url).path
        return entries.first { home.appending(path: $0.relativePath).path == path }
    }
}
