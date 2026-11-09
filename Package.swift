// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Hearth",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "FinanceCore", targets: ["FinanceCore"]),
        .executable(name: "Hearth", targets: ["HearthApp"]),
        .executable(name: "hearth-mcp", targets: ["HearthMCP"])
    ],
    dependencies: [.package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "0.12.1")],
    targets: [
        .target(name: "CSQLCipher", publicHeadersPath: "include", cSettings: [
            .define("NDEBUG"), .define("SQLITE_HAS_CODEC"), .define("SQLCIPHER_CRYPTO_CC"),
            .define("SQLITE_TEMP_STORE", to: "2"), .define("SQLITE_THREADSAFE", to: "1"),
            .define("SQLITE_ENABLE_FTS5"), .define("SQLITE_ENABLE_JSON1")
        ], linkerSettings: [.linkedFramework("Security"), .linkedFramework("CoreFoundation")]),
        .target(name: "FinanceCore", dependencies: ["CSQLCipher"], linkerSettings: [.linkedFramework("PDFKit"), .linkedFramework("Vision"), .linkedFramework("Security")]),
        // The one place Hearth is allowed to open a socket: loopback-only calls to
        // a local AI runtime. See Sources/LocalAI/Policy.swift for the rule.
        .target(name: "LocalAI"),
        // The single exception to loopback-only networking: an opted-in
        // read-only bank bridge. See Sources/BankBridge/SimpleFIN.swift.
        .target(name: "BankBridge"),
        .testTarget(name: "BankBridgeTests", dependencies: ["BankBridge", "FinanceCore"]),
        .executableTarget(name: "HearthApp", dependencies: ["FinanceCore", "LocalAI", "BankBridge"]),
        .executableTarget(name: "HearthMCP", dependencies: ["FinanceCore", .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "FinanceCoreTests", dependencies: ["FinanceCore", "LocalAI"])
    ],
    swiftLanguageModes: [.v5]
)
