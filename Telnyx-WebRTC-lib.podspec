Pod::Spec.new do |spec|

  spec.name         = "Telnyx-WebRTC-lib"
  spec.version      = "150.0.0"
  spec.summary      = "Google's WebRTC framework for iOS, built and namespaced by Telnyx."
  spec.description  = <<-DESC
  Google's WebRTC compiled for iOS by Telnyx as TelnyxWebRTC.xcframework. The module, bundle identifier
  and Objective-C classes (TNXRTC*) are namespaced, so it can be used in the same app as any other
  WebRTC build without conflicts. This is the WebRTC dependency of the Telnyx iOS Voice SDK.
  DESC

  spec.homepage     = "https://github.com/team-telnyx/ios-webrtc-library"
  spec.license      = { :type => 'BSD', :file => 'TelnyxWebRTC.xcframework/LICENSE' }
  spec.author       = { "Telnyx LLC" => "mobile.app.eng.chapter@telnyx.com" }
  spec.ios.deployment_target = '12.0'

  spec.source       = { :http => "https://github.com/team-telnyx/ios-webrtc-library/releases/download/150.0.0/TelnyxWebRTC-M150.xcframework.zip" }
  spec.vendored_frameworks = "TelnyxWebRTC.xcframework"

end
