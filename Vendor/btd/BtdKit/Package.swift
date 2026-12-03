// swift-tools-version: 6.2
// btd's BtdKit: the screen time recorder, the calendar feed and work items, with btd's
// tests (scripts/update-btd.sh copies them). GPLv3, like the rest of btd: see ../LICENSE.
import PackageDescription
let package = Package(
    name: "BtdKit",
    platforms: [.macOS(.v26)],
    products: [.library(name: "BtdKit", targets: ["BtdKit"])],
    dependencies: [.package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.11.1")],
    targets: [
        .target(name: "BtdKit", dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
                swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]),
        // btd's own tests, copied with the sources: `swift test --package-path Vendor/btd/BtdKit`.
        .testTarget(name: "BtdKitTests", dependencies: ["BtdKit"], resources: [.copy("Fixtures")]),
    ]
)
