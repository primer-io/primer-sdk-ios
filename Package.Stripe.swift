// swift-tools-version:5.3

import PackageDescription

let package = Package(
    name: "PrimerSDK",
    defaultLocalization: "en",
    platforms: [.iOS("15.0")],
    products: [.library(name: "PrimerSDK", targets: ["PrimerSDK"])],
    dependencies: [.package(url: "https://github.com/primer-io/primer-stripe-sdk-ios", from: "1.0.0")],
    targets: packageTargets,
    swiftLanguageVersions: [.v5]
)

private var packageTargets: [Target] {
    [
        .target(name: "PrimerSDK", dependencies: primerSDKDependencies, path: "Sources/PrimerSDK"),
        
        target(name: "PrimerFoundation"),
        target(name: "PrimerResources", resources: [.process("PrimerResources/Resources")]),
        
        target(name: "PrimerNetworking", dependencies: ["PrimerFoundation"]),
        target(name: "PrimerStepResolver", dependencies: ["PrimerFoundation"]),
        target(name: "PrimerCore", dependencies: ["PrimerFoundation", "PrimerResources"]),

        target(name: "PrimerUI", dependencies: ["PrimerFoundation", "PrimerResources", "PrimerCore"]),
        target(name: "PrimerBDCEngine", dependencies: ["PrimerFoundation", "PrimerStepResolver"]),
        
        target(name: "PrimerBDCCore", dependencies: ["PrimerBDCEngine", "PrimerFoundation", "PrimerStepResolver"]),
        target(name: "PrimerBDCUI", dependencies: ["PrimerFoundation", "PrimerStepResolver"]),

        .target(name: "TestsBootstrap", path: "Tests/Bootstrap"),
        sdkTestsTarget,
        
        testTarget(name: "PrimerBDCCore", dependencies: ["PrimerBDCCore", "PrimerFoundation", "PrimerStepResolver", "PrimerBDCEngine"]),
        testTarget(name: "PrimerBDCEngine", dependencies: ["PrimerBDCEngine"]),
        testTarget(name: "PrimerFoundation", dependencies: ["PrimerFoundation"]),
        testTarget(name: "PrimerStepResolver", dependencies: ["PrimerStepResolver"]),
    ]
}

private var primerSDKDependencies: [Target.Dependency] {
    [
        .product(name: "PrimerStripeSDK", package: "primer-stripe-sdk-ios"),
        "PrimerBDCCore",
        "PrimerBDCEngine",
        "PrimerBDCUI",
        "PrimerFoundation",
        "PrimerStepResolver",
        "PrimerCore",
        "PrimerNetworking",
        "PrimerResources",
        "PrimerUI"
    ]
}

private var sdkTestsTarget: Target {
    .testTarget(
        name: "Tests",
        dependencies: [.product(name: "PrimerStripeSDK", package: "primer-stripe-sdk-ios"), .byName(name: "PrimerSDK"), "TestsBootstrap"],
        path: "Tests/",
        sources: ["Stripe/", "Utilities/"]
    )
}

private func target(name: String, dependencies: [Target.Dependency] = [], resources: [Resource] = []) -> Target {
    .target(name: name, dependencies: dependencies, path: "Modules/\(name)/Sources", resources: resources)
}

private func testTarget(name: String, dependencies: [Target.Dependency]) -> Target {
    .testTarget(name: "\(name)Tests", dependencies: dependencies, path: "Modules/\(name)/Tests/\(name)Tests")
}
