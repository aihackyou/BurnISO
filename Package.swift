// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BurnISO",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "BurnISO",
            path: "Sources/BurnISO",
            linkerSettings: [
                .linkedFramework("DiskArbitration"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("Security")
            ]
        )
    ]
)
