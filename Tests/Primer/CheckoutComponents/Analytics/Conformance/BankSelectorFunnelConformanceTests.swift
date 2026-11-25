//
//  BankSelectorFunnelConformanceTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// The exact events a Dot Pay payment sends through a real checkout, after the funnel rules.
@available(iOS 15.0, *)
@MainActor
final class BankSelectorFunnelConformanceTests: XCTestCase {

    private typealias Sent = FunnelAnalyticsInteractor.Sent

    private let dotPay = PrimerPaymentMethodType.adyenDotPay.rawValue
    private let dotPayMethod = PrimerPaymentMethod(
        id: "dotpay-config-id",
        implementationType: .nativeSdk,
        type: PrimerPaymentMethodType.adyenDotPay.rawValue,
        name: "Dot Pay",
        processorConfigId: Mocks.Static.Strings.processorConfigId,
        surcharge: nil,
        options: nil,
        displayMetadata: nil
    )
    private let funnel = FunnelAnalyticsInteractor()
    private let banks = MockBankSelectorRepository()
    private let repository = MockWebRedirectRepository()
    private var sut: DefaultCheckoutScope!
    private var integrationType: PrimerSDKIntegrationType?

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        // The shared core asks the merchant before it creates a payment, and only CheckoutComponents answers itself.
        integrationType = PrimerInternal.shared.sdkIntegrationType
        PrimerInternal.shared.sdkIntegrationType = .checkoutComponents
        repository.resumePaymentResult = .success(PaymentResult(paymentId: "mock_payment_id", status: .success, paymentMethodType: dotPay))
    }

    override func tearDown() async throws {
        sut = nil
        PrimerInternal.shared.sdkIntegrationType = integrationType
        SDKSessionHelper.tearDown()
        DependencyContainer.register(PrimerSettings() as PrimerSettingsProtocol)
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_onlyMethodPaidWithAPickedBank_endsInSuccess() async throws {
        sut = try await makeSettledScope(paymentMethods: [dotPayMethod])

        try await pickBank()

        try await funnel.waitFor(.paymentSuccess)
        try await funnel.settle()
        let sent = await funnel.sent
        XCTAssertEqual(sent, [
            Sent(.checkoutFlowStarted),
            Sent(.paymentMethodSelection, dotPay, attempt: 1),
            Sent(.paymentProcessingStarted, dotPay, attempt: 1),
            Sent(.paymentRedirectToThirdParty, dotPay, attempt: 1),
            Sent(.paymentReturnedFromThirdParty, dotPay, attempt: 1),
            Sent(.paymentSubmitted, dotPay, attempt: 1),
            Sent(.paymentSuccess, dotPay, attempt: 1)
        ])
        XCTAssertEqual(repository.lastTokenizePaymentMethodType, dotPay)
        XCTAssertEqual(repository.lastTokenizeSessionInfo?.issuer, "66")
    }

    // A second method gives the shopper a list to go back to, so closing the bank page keeps the checkout open.
    func test_closingTheBankPage_isAShopperCancelAndNoFailure() async throws {
        repository.openWebAuthResult = .failure(PrimerError.cancelled(paymentMethodType: dotPay))
        sut = try await makeSettledScope(paymentMethods: [dotPayMethod, Mocks.PaymentMethods.paymentCardPaymentMethod])
        try await funnel.waitFor(.checkoutFlowStarted)

        sut.paymentMethodSelection.onPaymentMethodSelected(paymentMethod: CheckoutPaymentMethod(id: dotPay, type: dotPay, name: "Dot Pay"))
        try await pickBank()

        try await funnel.waitFor(.paymentMethodUnselected)
        try await funnel.settle()
        let sent = await funnel.sent
        XCTAssertEqual(sent, [
            Sent(.checkoutFlowStarted),
            Sent(.paymentMethodSelection, dotPay, attempt: 1),
            Sent(.paymentProcessingStarted, dotPay, attempt: 1),
            Sent(.paymentRedirectToThirdParty, dotPay, attempt: 1),
            Sent(.paymentMethodUnselected, dotPay, attempt: 1, reason: "shopper_cancel")
        ])
        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
    }

    // MARK: - Helpers

    private func pickBank() async throws {
        let scope = try XCTUnwrap(sut.getPaymentMethodScope(DefaultBankSelectorScope.self))
        _ = try await awaitValue(scope.state, matching: { $0.status == .bankSelection })
        scope.selectBank(MockBankSelectorRepository.banks[0])
    }

    private func makeSettledScope(paymentMethods: [PrimerPaymentMethod]) async throws -> DefaultCheckoutScope {
        SDKSessionHelper.setUp(withPaymentMethods: paymentMethods)
        // A redirect needs a return URL scheme.
        DependencyContainer.register(
            PrimerSettings(paymentMethodOptions: PrimerPaymentMethodOptions(urlScheme: "testapp://payment")) as PrimerSettingsProtocol
        )
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration,
            analyticsInteractor: funnel
        )
        let interactor = ProcessWebRedirectPaymentInteractorImpl(
            repository: repository,
            clientSessionActionsFactory: { MockClientSessionActionsModule() },
            deeplinkAbilityProvider: MockDeeplinkAbilityProvider(),
            analytics: funnel
        )
        _ = try await container.register(ProcessWebRedirectPaymentInteractor.self)
            .asSingleton()
            .with { _ in interactor }
        _ = try await container.register(BankSelectorRepository.self)
            .asSingleton()
            .with { [banks] _ in banks }
        await DIContainer.setContainer(container)

        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator())
        )
        for _ in 0 ..< 200 {
            if case .initializing = scope.currentState {} else { return scope }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw TestError.timeout
    }
}
