// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "TeXFlow",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "TeXFlow", targets: ["TeXFlow"]),
    ],
    targets: [
        // 纯逻辑模块：词法分析、日志解析、SyncTeX、BibTeX、索引（不依赖 AppKit，便于测试）
        .target(name: "TeXFlowCore", path: "Sources/TeXFlowCore"),
        // macOS 应用本体
        .executableTarget(
            name: "TeXFlow",
            dependencies: ["TeXFlowCore"],
            path: "Sources/TeXFlow"
        ),
        .testTarget(
            name: "TeXFlowCoreTests",
            dependencies: ["TeXFlowCore"],
            path: "Tests/TeXFlowCoreTests",
            exclude: ["sample1.log.txt", "ctex-sample.log.txt"]
        ),
    ]
)
