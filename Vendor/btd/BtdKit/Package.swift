// swift-tools-version: 6.2
// btd's BtdKit, only the library the screen time recorder needs (scripts/update-btd.sh
// copies the sources). GPLv3, like the rest of btd: see ../LICENSE.
import PackageDescription
let package = Package(
    name: "BtdKit",
    platforms: [.macOS(.v26)],
    products: [.library(name: "BtdKit", targets: ["BtdKit"])],
    dependencies: [.package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.11.1")],
    targets: [
        .target(name: "BtdKit", dependencies: [.product(name: "GRDB", package: "GRDB.swift")],
                swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]),
    ]
)
