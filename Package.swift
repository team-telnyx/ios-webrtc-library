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
            url: "https://github.com/team-telnyx/ios-webrtc-library/releases/download/150.0.1/TelnyxWebRTC-M150.xcframework.zip",
            checksum: "6c353d8cd651ee0087ee6e3cabfce447e81c0e75978de24482c40e668626c5ea"
        ),
    ]
)
