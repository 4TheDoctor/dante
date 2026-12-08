// swift-tools-version: 6.2
import PackageDescription

// Everything the iPhone remote knows that is not a screen: what Dante's API answers, how to ask it,
// and the state each screen shows. The app target only draws it.
let package = Package(
    name: "DanteRemoteKit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [.library(name: "DanteRemoteKit", targets: ["DanteRemoteKit"])],
    targets: [
        .target(name: "DanteRemoteKit"),
        .testTarget(name: "DanteRemoteKitTests", dependencies: ["DanteRemoteKit"]),
    ]
)
