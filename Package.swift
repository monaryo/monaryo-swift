// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MonaryoSwift",
    platforms: [
        .iOS(.v15),
        .macOS(.v12),
    ],
    products: [
        .library(name: "MonaryoSwift", targets: ["MonaryoSwift"]),
    ],
    targets: [
        .target(
            name: "MonaryoSwift",
            path: "Sources/MonaryoSwift",
            // Apple gizlilik bildirimi (required reason API'leri ve toplanan veri) uygulamaya kaynak paketiyle girer.
            resources: [.copy("PrivacyInfo.xcprivacy")]
        ),
        .testTarget(
            name: "MonaryoSwiftTests",
            dependencies: ["MonaryoSwift"],
            path: "Tests/MonaryoSwiftTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
