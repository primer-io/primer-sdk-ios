//
//  MultibancoFunnelConformanceTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// The exact events a Multibanco voucher sends through a real checkout, after the funnel rules.
@available(iOS 15.0, *)
@MainActor
final class MultibancoFunnelConformanceTests: XCTestCase {

    private typealias Sent = FunnelAnalyticsInteractor.Sent

    private let multibanco = Mocks.PaymentMethods.multibancoPaymentMethod.type
    private let funnel = FunnelAnalyticsInteractor()
    private let repository = MockMultibancoRepository()
    private var sut: DefaultCheckoutScope!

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

    // An unpaid voucher still counts as a successful payment.
    func test_confirmedVoucher_sendsSuccess() async throws {
        sut = try await makeSettledScope()

        try confirm()

        try await funnel.waitFor(.paymentSuccess)
        try await funnel.settle()
        let sent = await funnel.sent
        XCTAssertEqual(sent, [
            Sent(.checkoutFlowStarted),
            Sent(.paymentMethodSelection, multibanco, attempt: 1),
            Sent(.paymentProcessingStarted, multibanco, attempt: 1),
            Sent(.paymentSubmitted, multibanco, attempt: 1),
            Sent(.paymentSuccess, multibanco, attempt: 1)
        ])
        XCTAssertEqual(repository.payCallCount, 1)
    }

    func test_declinedVoucher_sendsFailure() async throws {
        repository.payResults = [.failure(PrimerError.unknown(message: "declined"))]
        sut = try await makeSettledScope()

        try confirm()

        try await funnel.waitFor(.paymentFailure)
        try await funnel.settle()
        let sent = await funnel.sent
        XCTAssertEqual(sent, [
            Sent(.checkoutFlowStarted),
            Sent(.paymentMethodSelection, multibanco, attempt: 1),
            Sent(.paymentProcessingStarted, multibanco, attempt: 1),
            Sent(.paymentSubmitted, multibanco, attempt: 1),
            Sent(.paymentFailure, multibanco, attempt: 1)
        ])
    }

    // MARK: - Helpers

    private func confirm() throws {
        try XCTUnwrap(sut.getPaymentMethodScope(DefaultMultibancoScope.self)).submit()
    }

    private func makeSettledScope() async throws -> DefaultCheckoutScope {
        SDKSessionHelper.setUp(withPaymentMethods: [Mocks.PaymentMethods.multibancoPaymentMethod])
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration,
            analyticsInteractor: funnel
        )
        _ = try await container.register(MultibancoRepository.self)
            .asSingleton()
            .with { [repository] _ in repository }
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
