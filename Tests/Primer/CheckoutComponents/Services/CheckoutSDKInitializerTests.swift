//
//  CheckoutSDKInitializerTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@_spi(PrimerInternal) @testable import PrimerSDK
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

    func test_refreshConfiguration_whenTheFetchFails_keepsTheCurrentClientTokenAndConfiguration() async {
        await refreshFailing(makeSUT())

        XCTAssertEqual(AppState.current.clientToken, MockAppState.mockClientToken)
        XCTAssertEqual(AppState.current.apiConfiguration?.coreUrl, "before")
    }

    func test_refreshConfiguration_whenCleanedUpDuringTheFetch_keepsTheSessionCleared() async {
        let sut = makeSUT()

        await refreshFailing(sut) { sut.cleanup() }

        XCTAssertNil(AppState.current.clientToken)
        XCTAssertNil(AppState.current.apiConfiguration)
    }

    func test_refreshConfiguration_whenAnotherCheckoutStartsDuringTheFetch_putsNothingBack() async {
        await refreshFailing(makeSUT()) { PrimerInternal.shared.checkoutSessionId = UUID().uuidString }

        XCTAssertNil(AppState.current.clientToken)
        XCTAssertNil(AppState.current.apiConfiguration)
    }

    private func makeSUT() -> CheckoutSDKInitializer {
        CheckoutSDKInitializer(
            clientToken: MockAppState.mockClientToken,
            primerSettings: PrimerSettings(),
            navigator: CheckoutNavigator(),
            presentationContext: .fromPaymentSelection
        )
    }

    private func refreshFailing(
        _ sut: CheckoutSDKInitializer,
        duringFetch: @escaping @MainActor () -> Void = {}
    ) async {
        AppState.current.clientToken = MockAppState.mockClientToken
        AppState.current.apiConfiguration = configuration(coreUrl: "before")
        PrimerAPIConfigurationModule.apiClient = FailingAPIClient(duringFetch: duringFetch)

        do {
            try await sut.refreshConfiguration()
            XCTFail("Expected the refresh to throw")
        } catch {
            XCTAssertEqual((error as NSError).domain, FailingAPIClient.errorDomain)
        }
    }

    private func resetGlobalState() {
        ConfigurationCache.shared.clearCache()
        PrimerAPIConfigurationModule.resetSession()
        PrimerAPIConfigurationModule.apiClient = nil
        PrimerInternal.shared.checkoutSessionId = nil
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

private final class FailingAPIClient: MockPrimerAPIClient {

    static let errorDomain = "FailingAPIClient"

    private let duringFetch: @MainActor () -> Void

    init(duringFetch: @escaping @MainActor () -> Void) {
        self.duringFetch = duringFetch
        super.init()
    }

    override func fetchConfiguration(
        clientToken: DecodedJWTToken,
        requestParameters: Request.URLParameters.Configuration?
    ) async throws -> (PrimerAPIConfiguration, [String: String]?) {
        await duringFetch()
        throw NSError(domain: Self.errorDomain, code: 1)
    }
}
