// swift-tools-version:5.3
import PackageDescription

let package = Package(
    name: "TelnyxWebRTC",
    platforms: [.iOS(.v12)],
    products: [
        .library(
            name: "TelnyxWebRTC",
            targets: ["TelnyxWebRTC"]),
    ],
    dependencies: [ ],
    targets: [
        .binaryTarget(
            name: "TelnyxWebRTC",
            url: "https://github.com/team-telnyx/ios-webrtc-library/releases/download/150.0.0/TelnyxWebRTC-M150.xcframework.zip",
            checksum: "ea6ebc39ba97b2b3aef808fb0397c8e6f6bb72ec6b123067972f0f1e1ec83c37"
        ),
    ]
)
