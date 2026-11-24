//
//  CheckoutSDKInitializerTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class CheckoutSDKInitializerTests: XCTestCase {

    private var apiClient: MockPrimerAPIClient!

    override func setUp() async throws {
        try await super.setUp()
        resetGlobalState()
        apiClient = MockPrimerAPIClient()
        apiClient.responseHeaders = [ConfigurationCachedData.CacheHeaderKey: "3600"]
        PrimerAPIConfigurationModule.apiClient = apiClient
    }

    override func tearDown() async throws {
        resetGlobalState()
        DependencyContainer.register(PrimerSettings() as PrimerSettingsProtocol)
        apiClient = nil
        try await super.tearDown()
    }

    func test_refreshConfiguration_withCachingEnabled_fetchesTheUpdatedConfiguration() async throws {
        let settings = PrimerSettings(clientSessionCachingEnabled: true)
        DependencyContainer.register(settings as PrimerSettingsProtocol)
        let sut = CheckoutSDKInitializer(
            clientToken: MockAppState.mockClientToken,
            primerSettings: settings,
            navigator: CheckoutNavigator(),
            presentationContext: .fromPaymentSelection
        )
        apiClient.fetchConfigurationResult = (configuration(coreUrl: "before"), nil)
        try await sut.refreshConfiguration()
        XCTAssertNotNil(ConfigurationCache.shared.data(forKey: try XCTUnwrap(PrimerAPIConfigurationModule.cacheKey)))

        apiClient.fetchConfigurationResult = (configuration(coreUrl: "after"), nil)
        try await sut.refreshConfiguration()

        XCTAssertEqual(PrimerAPIConfigurationModule.apiConfiguration?.coreUrl, "after")
    }

    private func resetGlobalState() {
        ConfigurationCache.shared.clearCache()
        PrimerAPIConfigurationModule.resetSession()
        PrimerAPIConfigurationModule.apiClient = nil
    }

    private func configuration(coreUrl: String) -> PrimerAPIConfiguration {
        PrimerAPIConfiguration(
            coreUrl: coreUrl,
            pciUrl: "https://pci.primer.io",
            binDataUrl: "https://bindata.primer.io",
            assetsUrl: "https://assets.staging.core.primer.io",
            clientSession: nil,
            paymentMethods: [],
            primerAccountId: nil,
            keys: nil,
            checkoutModules: nil
        )
    }
}
