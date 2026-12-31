//
//  DefaultCheckoutScopeHiddenApplePayTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@_spi(PrimerInternal) @testable import PrimerNetworking
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class DefaultCheckoutScopeHiddenApplePayTests: XCTestCase {

    private var sut: DefaultCheckoutScope!
    private let card = PrimerPaymentMethodType.paymentCard.rawValue

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        sut = nil
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    private func makeScope(paymentMethods: [PrimerPaymentMethod], isInlineFlow: Bool) async throws -> DefaultCheckoutScope {
        SDKSessionHelper.setUp(withPaymentMethods: paymentMethods)
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration)
        _ = try await container.register(HeadlessRepository.self).asSingleton().with { _ in MockHeadlessRepository() }
        await DIContainer.setContainer(container)

        let scope = DefaultCheckoutScope(
            clientToken: TestData.Tokens.valid,
            settings: PrimerSettings(paymentHandling: .auto, uiOptions: PrimerUIOptions(isInitScreenEnabled: false)),
            navigator: CheckoutNavigator(coordinator: CheckoutCoordinator()),
            isInlineFlow: isInlineFlow,
            canPayWithApplePay: { false }
        )
        try await withTimeout(3.0) {
            while scope.navigationState == .loading { await Task.yield() }
        }
        return scope
    }

    func test_inline_methodLeftAloneByHidingApplePay_cancelReturnsToTheMerchantsList() async throws {
        sut = try await makeScope(
            paymentMethods: [ApplePayTestData.applePayPaymentMethod, Mocks.PaymentMethods.paymentCardPaymentMethod],
            isInlineFlow: true
        )
        XCTAssertEqual(sut.availablePaymentMethods.map(\.type), [card])

        let context = try DefaultCheckoutScope.validated(from: sut).1
        // What a method scope does when the shopper cancels.
        sut.cancelActivePaymentMethod(returnToSelection: context.shouldShowBackButton)

        XCTAssertEqual(context, .fromPaymentSelection)
        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
    }

    func test_inline_methodAloneFromTheBackend_keepsTheDirectContext() async throws {
        sut = try await makeScope(paymentMethods: [Mocks.PaymentMethods.paymentCardPaymentMethod], isInlineFlow: true)

        XCTAssertEqual(try DefaultCheckoutScope.validated(from: sut).1, .direct)
    }

    func test_modal_methodLeftAloneByHidingApplePay_keepsTheDirectContext() async throws {
        sut = try await makeScope(
            paymentMethods: [ApplePayTestData.applePayPaymentMethod, Mocks.PaymentMethods.paymentCardPaymentMethod],
            isInlineFlow: false
        )

        XCTAssertEqual(sut.navigationState, .paymentMethod(card))
        XCTAssertEqual(try DefaultCheckoutScope.validated(from: sut).1, .direct)
    }
}
