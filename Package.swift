// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TallyBook",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "FinanceCore", targets: ["FinanceCore"]),
        .executable(name: "TallyBook", targets: ["TallyBookApp"]),
        .executable(name: "tallybook-mcp", targets: ["TallyBookMCP"])
    ],
    dependencies: [.package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "0.12.1")],
    targets: [
        .target(name: "CSQLCipher", publicHeadersPath: "include", cSettings: [
            .define("NDEBUG"), .define("SQLITE_HAS_CODEC"), .define("SQLCIPHER_CRYPTO_CC"),
            .define("SQLITE_TEMP_STORE", to: "2"), .define("SQLITE_THREADSAFE", to: "1"),
            .define("SQLITE_ENABLE_FTS5"), .define("SQLITE_ENABLE_JSON1")
        ], linkerSettings: [.linkedFramework("Security"), .linkedFramework("CoreFoundation")]),
        .target(name: "FinanceCore", dependencies: ["CSQLCipher"], linkerSettings: [.linkedFramework("PDFKit"), .linkedFramework("Vision"), .linkedFramework("Security")]),
        // The one place Tally Book is allowed to open a socket: loopback-only calls to
        // a local AI runtime. See Sources/LocalAI/Policy.swift for the rule.
        .target(name: "LocalAI"),
        // The single exception to loopback-only networking: an opted-in
        // read-only bank bridge. See Sources/BankBridge/SimpleFIN.swift.
        .target(name: "BankBridge"),
        .testTarget(name: "BankBridgeTests", dependencies: ["BankBridge", "FinanceCore"]),
        .executableTarget(name: "TallyBookApp", dependencies: ["FinanceCore", "LocalAI", "BankBridge"]),
        .executableTarget(name: "TallyBookMCP", dependencies: ["FinanceCore", .product(name: "MCP", package: "swift-sdk")]),
        .testTarget(name: "AskAppTests", dependencies: ["TallyBookApp", "FinanceCore", "LocalAI"]),
        .testTarget(name: "FinanceCoreTests", dependencies: ["FinanceCore", "LocalAI"])
    ],
    swiftLanguageModes: [.v5]
)
