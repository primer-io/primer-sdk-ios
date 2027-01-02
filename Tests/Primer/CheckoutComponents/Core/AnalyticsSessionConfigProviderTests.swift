//
//  AnalyticsSessionConfigProviderTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
final class AnalyticsSessionConfigProviderTests: XCTestCase {

    private let tokenWithIds = AnalyticsTestTokens.withIds
    private let tokenWithoutIds = AnalyticsTestTokens.withoutIds

    override func tearDown() {
        super.tearDown()
        PrimerAPIConfigurationModule.clientToken = nil
        PrimerAPIConfigurationModule.apiConfiguration = nil
    }

    func test_makeAnalyticsSessionConfig_fallsBackToClientTokenPayload() {
        // Given
        let module = PrimerAPIConfigurationModule()
        PrimerAPIConfigurationModule.clientToken = tokenWithIds
        PrimerAPIConfigurationModule.apiConfiguration = nil

        // When
        let result = module.makeAnalyticsSessionConfig(
            checkoutSessionId: TestData.Analytics.checkoutSessionId,
            clientToken: tokenWithIds,
            sdkVersion: TestData.Analytics.sdkVersion
        )

        // Then
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.clientSessionId, TestData.Analytics.tokenSessionId)
        XCTAssertEqual(result?.primerAccountId, TestData.Analytics.tokenAccountId)
        XCTAssertEqual(result?.environment, .sandbox)
    }

    func test_makeAnalyticsSessionConfig_returnsNilWhenIdentifiersMissing() {
        // Given
        let module = PrimerAPIConfigurationModule()
        PrimerAPIConfigurationModule.clientToken = tokenWithoutIds
        PrimerAPIConfigurationModule.apiConfiguration = nil

        // When
        let result = module.makeAnalyticsSessionConfig(
            checkoutSessionId: TestData.Analytics.checkoutSessionId,
            clientToken: tokenWithoutIds,
            sdkVersion: TestData.Analytics.sdkVersion
        )

        // Then
        XCTAssertNil(result)
    }
}

@available(iOS 15.0, *)
@MainActor
final class CheckoutSDKInitializerAnalyticsProviderTests: XCTestCase {

    private let tokenWithIds = AnalyticsTestTokens.withIds

    override func tearDown() {
        super.tearDown()
        PrimerInternal.shared.checkoutSessionId = nil
        PrimerInternal.shared.sdkIntegrationType = nil
        PrimerInternal.shared.sdkIntegrationProduct = nil
        PrimerInternal.shared.intent = nil
        RemoteLogContext.shared.checkoutSessionId = nil
    }

    func test_cleanup_endsTheLegacyCheckoutSession() async throws {
        let initializer = CheckoutSDKInitializer(
            clientToken: tokenWithIds,
            primerSettings: PrimerSettings(),
            navigator: CheckoutNavigator(),
            presentationContext: .fromPaymentSelection,
            configurationModule: StubConfigurationModule()
        )
        _ = try await initializer.initialize()
        XCTAssertTrue(Primer.shared.checkoutSessionIsActive())

        initializer.cleanup()

        XCTAssertFalse(Primer.shared.checkoutSessionIsActive())
    }

    func test_cleanup_keepsALegacyCheckoutSessionAnotherCheckoutSet() async throws {
        let initializer = CheckoutSDKInitializer(
            clientToken: tokenWithIds,
            primerSettings: PrimerSettings(),
            navigator: CheckoutNavigator(),
            presentationContext: .fromPaymentSelection,
            configurationModule: StubConfigurationModule()
        )
        _ = try await initializer.initialize()
        PrimerInternal.shared.checkoutSessionId = "another-checkout"

        initializer.cleanup()

        XCTAssertEqual(PrimerInternal.shared.checkoutSessionId, "another-checkout")
    }

    // Drop-in or Headless can start its own session while a checkout is on screen.
    func test_presenterClose_endsOnlyTheLegacyCheckoutSessionOfTheCheckoutItCloses() async throws {
        let presenter = PrimerCheckoutPresenter.shared
        let closes: [(name: String, close: @MainActor () -> Void)] = [
            ("closeWithDismiss", { presenter.closeWithDismiss() }),
            ("swipe", { presenter.handleInteractiveDismiss() }),
            ("dismiss()", { PrimerCheckoutPresenter.dismiss() })
        ]
        for (name, close) in closes {
            for newerSession in [nil, "another-checkout"] {
                // Given
                let navigator = CheckoutNavigator()
                let initializer = CheckoutSDKInitializer(
                    clientToken: tokenWithIds,
                    primerSettings: PrimerSettings(),
                    navigator: navigator,
                    presentationContext: .fromPaymentSelection,
                    configurationModule: StubConfigurationModule()
                )
                _ = try await initializer.initialize()
                if let newerSession { PrimerInternal.shared.checkoutSessionId = newerSession }
                let sheet = InstantlyClosingSheet()
                presenter.hasDeliveredResult = false
                presenter.activeNavigator = navigator
                presenter.activeCheckoutController = sheet

                // When
                close()

                // Then
                XCTAssertEqual(PrimerInternal.shared.checkoutSessionId, newerSession, name)
                XCTAssertNil(presenter.activeNavigator)
            }
        }
    }

    func test_initialize_withValidToken_invokesAnalyticsConfigProvider() async throws {
        // Given
        let configurationModule = StubConfigurationModule()
        let initializer = CheckoutSDKInitializer(
            clientToken: tokenWithIds,
            primerSettings: PrimerSettings(),
            navigator: CheckoutNavigator(),
            presentationContext: .fromPaymentSelection,
            configurationModule: configurationModule
        )

        // When
        _ = try await initializer.initialize()

        // Then
        XCTAssertEqual(configurationModule.setupSessionCallCount, 1)
        XCTAssertEqual(configurationModule.capturedConfigParameters?.clientToken, tokenWithIds)
        XCTAssertEqual(configurationModule.capturedConfigParameters?.checkoutSessionId, PrimerInternal.shared.checkoutSessionId)
        XCTAssertFalse(configurationModule.capturedConfigParameters?.sdkVersion.isEmpty ?? true)
        XCTAssertNotNil(RemoteLogContext.shared.checkoutSessionId)
        XCTAssertEqual(RemoteLogContext.shared.checkoutSessionId, PrimerInternal.shared.checkoutSessionId)
    }

    func test_initialize_whenCoreDismissClearsItsId_logsKeepTheCheckoutSessionId() async throws {
        let initializer = CheckoutSDKInitializer(
            clientToken: tokenWithIds,
            primerSettings: PrimerSettings(),
            navigator: CheckoutNavigator(),
            presentationContext: .fromPaymentSelection,
            configurationModule: StubConfigurationModule()
        )
        _ = try await initializer.initialize()
        let checkoutSessionId = PrimerInternal.shared.checkoutSessionId

        PrimerInternal.shared.checkoutSessionId = nil

        let sessionData = await LoggingSessionContext.shared.getSessionData()
        XCTAssertNotNil(checkoutSessionId)
        XCTAssertEqual(sessionData.checkoutSessionId, checkoutSessionId)
    }
}

/// The presenter's sheet, gone as soon as it is dismissed.
private final class InstantlyClosingSheet: UIViewController {
    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        completion?()
    }
}

private final class StubConfigurationModule: PrimerAPIConfigurationModuleProtocol, AnalyticsSessionConfigProviding {

    static var apiClient: PrimerAPIClientProtocol?
    static var clientToken: JWTToken?
    static var decodedJWTToken: DecodedJWTToken?
    static var apiConfiguration: PrimerAPIConfiguration?

    static func resetSession() {}

    var setupSessionCallCount = 0
    var capturedConfigParameters: (checkoutSessionId: String, clientToken: String, sdkVersion: String)?

    func setupSession(
        forClientToken clientToken: String,
        requestDisplayMetadata: Bool,
        requestClientTokenValidation: Bool,
        requestVaultedPaymentMethods: Bool
    ) async throws {
        setupSessionCallCount += 1
    }

    func updateSession(withActions actionsRequest: ClientSessionUpdateRequest) async throws {}

    func refreshSession() async throws {}

    func storeRequiredActionClientToken(_ newClientToken: String) async throws {}

    func makeAnalyticsSessionConfig(
        checkoutSessionId: String,
        clientToken: String,
        sdkVersion: String
    ) -> AnalyticsSessionConfig? {
        capturedConfigParameters = (checkoutSessionId, clientToken, sdkVersion)
        return nil
    }
}

@available(iOS 15.0, *)
private enum AnalyticsTestTokens {

    static let withIds = JWTTestTokenFactory.makeJWT(payload: [
        "env": TestData.JWT.sandboxEnv,
        "clientSessionId": TestData.Analytics.tokenSessionId,
        "primerAccountId": TestData.Analytics.tokenAccountId
    ])

    static let withoutIds = JWTTestTokenFactory.makeJWT(payload: [
        "env": TestData.JWT.productionEnv
    ])
}

private enum JWTTestTokenFactory {

    static func makeJWT(
        header: [String: Any] = ["alg": "HS256", "typ": "JWT"],
        payload: [String: Any]
    ) -> String {
        let headerSegment = encode(json: header)
        let payloadSegment = encode(json: payload)
        let signatureSegment = base64URLEncode(Data("signature".utf8))
        return [headerSegment, payloadSegment, signatureSegment].joined(separator: ".")
    }

    private static func encode(json: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(json),
              let data = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) else {
            preconditionFailure("Failed to serialize JWT segment for tests.")
        }
        return base64URLEncode(data)
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
