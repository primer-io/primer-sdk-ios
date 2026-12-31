//
//  DefaultCheckoutScopeSingleMethodTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// The modal checkout opens its only payment method directly, so it must start it as a row tap would.
@available(iOS 15.0, *)
@MainActor
final class DefaultCheckoutScopeSingleMethodTests: XCTestCase {

    private let repository = MockWebRedirectRepository()
    private let ideal = Mocks.PaymentMethods.adyenIDealPaymentMethod
    private var sut: DefaultCheckoutScope!
    private var integrationType: PrimerSDKIntegrationType?

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        // The shared core asks the merchant before it creates a payment, and only CheckoutComponents answers itself.
        integrationType = PrimerInternal.shared.sdkIntegrationType
        PrimerInternal.shared.sdkIntegrationType = .checkoutComponents
        // A redirect needs a return URL scheme.
        DependencyContainer.register(
            PrimerSettings(paymentMethodOptions: PrimerPaymentMethodOptions(urlScheme: "testapp://payment")) as PrimerSettingsProtocol
        )
    }

    override func tearDown() async throws {
        sut = nil
        PrimerInternal.shared.sdkIntegrationType = integrationType
        SDKSessionHelper.tearDown()
        DependencyContainer.register(PrimerSettings() as PrimerSettingsProtocol)
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_launch_withOnlyAWebRedirectMethod_startsTheRedirect() async throws {
        repository.tokenizeResult = .failure(TestError.unknown)
        sut = try await makeSettledScope(paymentMethods: [ideal])

        await waitUntil { if case .failure = self.sut.navigationState { true } else { false } }

        XCTAssertEqual(repository.tokenizeCallCount, 1)
        XCTAssertEqual(repository.lastTokenizePaymentMethodType, ideal.type)
        XCTAssertNotEqual(sut.navigationState, .paymentMethod(ideal.type))
    }

    func test_launch_withOnlyCard_opensTheCardForm() async throws {
        sut = try await ContainerTestHelpers.createReadyCheckoutScope()

        XCTAssertEqual(sut.navigationState, .paymentMethod(TestData.PaymentMethodTypes.card))
    }

    func test_launch_withTwoMethods_showsTheListWithoutStartingEither() async throws {
        sut = try await makeSettledScope(paymentMethods: [Mocks.PaymentMethods.paymentCardPaymentMethod, ideal])

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertEqual(repository.tokenizeCallCount, 0)
    }

    func test_inlineLaunch_withOnlyAWebRedirectMethod_staysOnTheListWithoutStartingIt() async throws {
        sut = try await makeSettledScope(paymentMethods: [ideal], isInlineFlow: true)

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertEqual(repository.tokenizeCallCount, 0)
    }

    // The merchant decides on the loading screen, before the redirect's own screen opens.
    func test_launch_withOnlyAWebRedirectMethodAndAGate_asksBeforeOpeningIt() async throws {
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        sut = try await makeSettledScope(paymentMethods: [ideal]) { _, decisionHandler in decide = decisionHandler }
        await waitUntil { decide != nil }

        XCTAssertNotEqual(sut.navigationState, .paymentMethod(ideal.type))
        XCTAssertEqual(repository.tokenizeCallCount, 0)

        decide?(.abortPaymentCreation(withErrorMessage: "Terms not accepted"))
        await waitUntil { if case .failure = self.sut.navigationState { true } else { false } }
        XCTAssertEqual(repository.tokenizeCallCount, 0)
        XCTAssertTrue(sut.canRetryPayment)
    }

    // Without the init screen the sheet would stay empty while the merchant decides, so the launch reports loading.
    func test_launch_withOnlyAWebRedirectMethodAndAGate_reportsLoadingUntilTheMerchantAnswers() async throws {
        var decide: ((PrimerPaymentCreationDecision) -> Void)?
        sut = try await makeSettledScope(paymentMethods: [ideal]) { _, decisionHandler in decide = decisionHandler }
        await waitUntil { decide != nil }
        XCTAssertTrue(sut.isLaunchingPaymentMethod)

        decide?(.abortPaymentCreation())
        await waitUntil { if case .failure = self.sut.navigationState { true } else { false } }
        XCTAssertFalse(sut.isLaunchingPaymentMethod)
    }

    private func makeSettledScope(
        paymentMethods: [PrimerPaymentMethod],
        isInlineFlow: Bool = false,
        onBeforePaymentCreate: BeforePaymentCreateHandler? = nil
    ) async throws -> DefaultCheckoutScope {
        // The scope registers web-redirect types from the global configuration in its init.
        SDKSessionHelper.setUp(withPaymentMethods: paymentMethods)
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration
        )
        _ = try await container.register(WebRedirectRepository.self)
            .asSingleton()
            .with { [repository] _ in repository }
        await DIContainer.setContainer(container)

        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator()),
            isInlineFlow: isInlineFlow
        )
        scope.onBeforePaymentCreate = onBeforePaymentCreate
        await waitUntil { if case .initializing = scope.currentState { false } else { true } }
        return scope
    }

    private func waitUntil(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) async {
        for _ in 0 ..< 200 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for the condition", file: file, line: line)
    }
}
