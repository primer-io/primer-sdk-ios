//
//  RetailOutletsFunnelConformanceTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// The exact events a retail outlet voucher sends through a real checkout, after the funnel rules.
@available(iOS 15.0, *)
@MainActor
final class RetailOutletsFunnelConformanceTests: XCTestCase {

    private typealias Sent = FunnelAnalyticsInteractor.Sent

    private let retailOutlets = Mocks.PaymentMethods.xenditPaymentMethod.type
    private let funnel = FunnelAnalyticsInteractor()
    private let repository = MockRetailOutletsRepository()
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
    func test_voucherForAPickedOutlet_sendsSuccess() async throws {
        sut = try await makeSettledScope()

        try await pickOutlet()

        try await funnel.waitFor(.paymentSuccess)
        try await funnel.settle()
        let sent = await funnel.sent
        XCTAssertEqual(sent, [
            Sent(.checkoutFlowStarted),
            Sent(.paymentMethodSelection, retailOutlets, attempt: 1),
            Sent(.paymentDetailsEntered, retailOutlets, attempt: 1),
            Sent(.paymentProcessingStarted, retailOutlets, attempt: 1),
            Sent(.paymentSubmitted, retailOutlets, attempt: 1),
            Sent(.paymentSuccess, retailOutlets, attempt: 1)
        ])
        XCTAssertEqual(repository.paidOutletIds, ["ALFAMART"])
    }

    func test_declinedVoucher_sendsFailure() async throws {
        repository.payResults = [.failure(PrimerError.unknown(message: "declined"))]
        sut = try await makeSettledScope()

        try await pickOutlet()

        try await funnel.waitFor(.paymentFailure)
        try await funnel.settle()
        let sent = await funnel.sent
        XCTAssertEqual(sent, [
            Sent(.checkoutFlowStarted),
            Sent(.paymentMethodSelection, retailOutlets, attempt: 1),
            Sent(.paymentDetailsEntered, retailOutlets, attempt: 1),
            Sent(.paymentProcessingStarted, retailOutlets, attempt: 1),
            Sent(.paymentSubmitted, retailOutlets, attempt: 1),
            Sent(.paymentFailure, retailOutlets, attempt: 1)
        ])
    }

    // MARK: - Helpers

    private func pickOutlet() async throws {
        let scope = try XCTUnwrap(sut.getPaymentMethodScope(DefaultRetailOutletsScope.self))
        _ = try await awaitValue(scope.state, matching: { $0.status == .outletSelection })
        scope.selectOutlet(MockRetailOutletsRepository.outlets[0])
    }

    private func makeSettledScope() async throws -> DefaultCheckoutScope {
        SDKSessionHelper.setUp(withPaymentMethods: [Mocks.PaymentMethods.xenditPaymentMethod])
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration,
            analyticsInteractor: funnel
        )
        _ = try await container.register(RetailOutletsRepository.self)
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
