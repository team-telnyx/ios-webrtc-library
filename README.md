# Telnyx iOS WebRTC Library

🛰️ Google's WebRTC pre-compiled for iOS by Telnyx :telephone_receiver: :fire:

## What is this library?

This is a pre-compiled version of Google's WebRTC library for iOS, maintained by Telnyx. It is the WebRTC dependency of the [Telnyx iOS Voice SDK](https://github.com/team-telnyx/telnyx-webrtc-ios), and the iOS counterpart of the [Telnyx Android WebRTC Library](https://github.com/team-telnyx/telnyx-android-webrtc-library).

The framework is built from the official WebRTC [source code](https://webrtc.googlesource.com/src/). The only source changes rename it so it never conflicts with another WebRTC build in the same app; see [Namespace](#-namespace).

## What this library is NOT

This is NOT the Telnyx iOS Voice SDK ([https://github.com/team-telnyx/telnyx-webrtc-ios](https://github.com/team-telnyx/telnyx-webrtc-ios)). The Voice SDK is built on top of this library and provides a higher-level API for voice calling. If you want to add Telnyx calling to your app, use the [Voice SDK](https://github.com/team-telnyx/telnyx-webrtc-ios) instead of this library directly.

## 🏷 Namespace

Apps often contain more than one copy of WebRTC: for example from [stasel/WebRTC](https://github.com/stasel/WebRTC), or bundled inside another vendor's SDK. Every standard build uses the same names, which causes:

* **Swift Package Manager / CocoaPods**: version resolution conflicts or duplicate `WebRTC` modules.
* **App Store Connect**: rejection for a duplicate `CFBundleIdentifier` (`org.webrtc.WebRTC`).
* **Runtime**: the Objective-C runtime keeps only one class per name per process, so two `RTCPeerConnection` classes means one library silently runs the other's code.

This build renames all of them:

| | Standard WebRTC | Telnyx WebRTC |
|---|---|---|
| SPM package / product | `WebRTC` | `TelnyxWebRTC` |
| CocoaPods pod | `WebRTC-lib` | `Telnyx-WebRTC-lib` |
| Module / framework | `import WebRTC` | `import TelnyxWebRTC` |
| Bundle identifier | `org.webrtc.WebRTC` | `com.telnyx.webrtc.lib` |
| Objective-C classes and protocols | `RTCPeerConnection` | `TNXRTCPeerConnection` |
| Internal Objective-C classes | `RTCNetworkMonitor` | `TNXRTCNetworkMonitor` |
| Categories on Apple classes | `UIDevice (RTCDevice)` | `UIDevice (TNXRTCDevice)` |
| Methods added to Apple classes | `-[NSString stdString]` | `-[NSString tnx_stdString]` |

C functions, constants and enums (`RTCInitializeSSL()`, `kRTCMediaStreamTrackKindAudio`, `RTCSdpType`) and C++ symbols are not renamed: a dynamic framework resolves them by image (two-level namespace), so they cannot clash.

Each build is checked by [`scripts/verify_namespace.sh`](scripts/verify_namespace.sh), which fails the build if any framework name, bundle identifier, header import, Objective-C class, protocol, or category name or method on an Apple class is left in the standard namespace, and compiles and links a Swift test app against the framework.

## 📢 Requirements
* iOS 12+

| **Platform / arch** | arm64 | x86_64 |
|---------------------|-------|--------|
| **iOS (device)**    |  ✅   |  N/A   |
| **iOS (simulator)** |  ✅   |   ✅   |

## 🚚 Installation

### Swift Package Manager

```swift
dependencies: [
    .package(url: "https://github.com/team-telnyx/ios-webrtc-library.git", .upToNextMajor(from: "150.0.1"))
]
```

and add the `TelnyxWebRTC` product to your target.

### CocoaPods

```ruby
pod 'Telnyx-WebRTC-lib', '~> 150.0.1'
```

## 👷 Usage

```swift
import TelnyxWebRTC

let factory = TNXRTCPeerConnectionFactory()
```

All WebRTC Objective-C types carry the `TNX` prefix (`TNXRTCPeerConnection`, `TNXRTCAudioSession`, `TNXRTCMediaConstraints`, ...). C functions, constants and enums (`RTCInitializeSSL()`, `kRTCMediaStreamTrackKindAudio`, `RTCSdpType`, ...) keep their standard names.

To migrate code written against standard WebRTC, change `import WebRTC` to `import TelnyxWebRTC` and either rename the types or add typealiases, for example:

```swift
typealias RTCPeerConnection = TNXRTCPeerConnection
```

## 📦 Versioning

Versions follow the WebRTC/Chromium milestone: `150.0.0` is WebRTC M150 (`branch-heads/7871`). A rebuild of the same milestone increments the patch version (`150.0.1`). Milestones and branches are listed in the [Chromium dashboard](https://chromiumdash.appspot.com/branches).

## 🛠 Build

Builds run on GitHub Actions:

* **TelnyxWebRTC Manual Build** ([`webrtc-build.yml`](.github/workflows/webrtc-build.yml)): builds a WebRTC branch head and uploads the xcframework as a workflow artifact. Nothing is released.
* **TelnyxWebRTC Release** ([`webrtc-release.yml`](.github/workflows/webrtc-release.yml)): builds a milestone, creates a **draft** GitHub release with the xcframework and dSYMs, and opens a PR that updates `Package.swift` and the podspec. Merge the PR first, then publish the draft release, so the version tag is created on the commit that has the new checksum.

To build locally (macOS with Xcode, about 30–50 GB of free disk space and a few hours):

```bash
BRANCH=branch-heads/7871 IOS=true sh scripts/build.sh
```

The framework is written to `out/TelnyxWebRTC-<date>.xcframework.zip`. To clean up the WebRTC checkout run `sh scripts/clean.sh`.

For faster local iteration, `SKIP_SYNC=true` reuses the existing `src` checkout and `INCREMENTAL=true` keeps the previous build output so only changed files recompile. Don't use them for release builds.

To release a local build (requires the [`gh` CLI](https://cli.github.com)):

```bash
sh scripts/publish_release.sh 150            # updates Package.swift / podspec, commits, pushes, creates draft release 150.0.0
sh scripts/publish_release.sh 150 150.0.1    # rebuild of the same milestone
sh scripts/publish_release.sh 150 --dry-run  # only update the files, no release
```

The script re-runs the namespace verification on the zip, writes the checksum into `Package.swift`, commits and pushes that change, and uploads the xcframework and dSYMs to a **draft** release targeting that commit. Publish the draft to create the version tag.

How the build works:

1. [`scripts/build.sh`](scripts/build.sh) downloads `depot_tools` and the WebRTC source, and checks out the requested branch.
2. [`scripts/telnyx_patch.sh`](scripts/telnyx_patch.sh) renames the framework, bundle identifier and header imports; 7 internal classes that WebRTC declares without its prefix macro (e.g. `RTCNetworkMonitor`, `RTCNativeAudioSessionDelegateAdapter`, `RTCPeerConnectionFactoryBuilder`); 7 methods WebRTC adds to `NSString`, `UIDevice` and `AVCaptureSession` (to `tnx_…`); and the names of those categories (to `TNX…`). It also sets the `TNX` prefix as the default in the shipped `RTCMacros.h`, so apps see the same names as the binary.
3. The GN argument `rtc_objc_prefix="TNX"` prefixes all public Objective-C classes and protocols.
4. The device and simulator slices are combined into `TelnyxWebRTC.xcframework`.
5. [`scripts/verify_namespace.sh`](scripts/verify_namespace.sh) checks the result before it is zipped.

If a new milestone changes the WebRTC files the patch relies on, `telnyx_patch.sh` stops with an error naming the file, instead of producing a framework that isn't fully renamed.

## 📃 Licenses
* Build scripts: `BSD 3-Clause License`, based on [stasel/WebRTC](https://github.com/stasel/WebRTC) by Stasel. See [LICENSE.md](LICENSE.md).
* WebRTC: https://webrtc.org/support/license (included in each framework as `TelnyxWebRTC.xcframework/LICENSE`).
