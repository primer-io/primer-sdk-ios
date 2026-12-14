Pod::Spec.new do |s|
    s.name         = "PrimerSDK"
    s.version      = "3.0.0-beta.10"
    s.summary      = "Official iOS SDK for Primer"
    s.description  = <<-DESC
    This library contains the official iOS SDK for Primer. Install this Cocoapod to seemlessly integrate the Primer Checkout & API platform in your app.
    DESC
    s.homepage     = "https://www.primer.io"
    s.license      = { :type => "MIT", :file => "LICENSE" }
    s.author       = { "Primer" => "dx@primer.io" }
    s.source       = { :git => "https://github.com/primer-io/primer-sdk-ios.git", :tag => "#{s.version}" }

    s.swift_version = '5'
    s.ios.deployment_target = '15.0'

    s.default_subspec = "Core"
    s.ios.frameworks  = "Foundation", "UIKit"

    s.subspec "Core" do |ss|
        ss.ios.source_files = "Sources/PrimerSDK/Classes/**/*.{h,m,swift}"
        ss.dependency "PrimerCore", "= #{s.version}"
        ss.dependency "PrimerBDCEngine", "= #{s.version}"
        ss.dependency "PrimerBDCCore", "= #{s.version}"
        ss.dependency "PrimerBDCUI", "= #{s.version}"
        ss.dependency "PrimerFoundation", "= #{s.version}"
        ss.dependency "PrimerStepResolver", "= #{s.version}"
        ss.dependency "PrimerNetworking", "= #{s.version}"
        ss.dependency "PrimerResources", "= #{s.version}"
        ss.dependency "PrimerUI", "= #{s.version}"
        ss.ios.pod_target_xcconfig = {
            "FRAMEWORK_SEARCH_PATHS" => [
                "$(inherited)",
                "${PODS_CONFIGURATION_BUILD_DIR}/Primer3DS",
                "${PODS_CONFIGURATION_BUILD_DIR}/PrimerKlarnaSDK",
                "${PODS_CONFIGURATION_BUILD_DIR}/PrimerIPay88MYSDK",
                "${PODS_CONFIGURATION_BUILD_DIR}/PrimerNolPaySDK",
                "${PODS_XCFRAMEWORKS_BUILD_DIR}/PrimerKlarnaSDK",
                "${PODS_XCFRAMEWORKS_BUILD_DIR}/PrimerStripeSDK"
            ],
            "SWIFT_ENABLE_EXPLICIT_MODULES" => "NO"
        }
    end
end
