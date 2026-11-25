//
//  IPay88PaymentMethodTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class IPay88PaymentMethodTests: XCTestCase {

    override func tearDown() async throws {
        PaymentMethodRegistry.shared.reset()
        try await super.tearDown()
    }

    func test_register_addsIPay88CardToRegistry() {
        PaymentMethodRegistry.shared.reset()

        IPay88PaymentMethod.register()

        XCTAssertTrue(PaymentMethodRegistry.shared.registeredTypes.contains(IPay88TestData.type))
    }

    #if !canImport(PrimerIPay88MYSDK)
        func test_isSDKLinked_withoutTheModule_isFalse() {
            XCTAssertFalse(IPay88PaymentMethod.isSDKLinked)
        }
    #endif

    func test_checkoutScope_registersIPay88OnlyWhenTheModuleIsLinked() {
        _ = makeCheckoutScope()

        XCTAssertEqual(PaymentMethodRegistry.shared.registeredTypes.contains(IPay88TestData.type), IPay88PaymentMethod.isSDKLinked)
    }

    func test_createScope_cancelsThroughTheRepositoryThePaymentUses() async throws {
        let container = try await ContainerTestHelpers.createTestContainer()
        let factory = RepositoryFactory()
        _ = try await container.register(IPay88Repository.self).asTransient().with { _ in factory.make() }
        let checkoutScope = makeCheckoutScope()

        let scope = try await IPay88PaymentMethod.createScope(checkoutScope: checkoutScope, diContainer: container)
        scope.checkoutDidClose()

        XCTAssertEqual((scope as? DefaultWebRedirectScope)?.paymentMethodType, IPay88TestData.type)
        XCTAssertEqual(factory.made.count, 1)
        XCTAssertEqual(factory.made.first?.calls, ["cancelPolling"])
    }

    func test_missingValues_withACompleteSession_isEmpty() {
        let session = clientSession(order: IPay88TestData.order(), customer: IPay88TestData.customer())

        XCTAssertEqual(IPay88PaymentMethod.missingValues(for: IPay88TestData.paymentMethod(), in: session, amount: 123_456), [])
    }

    func test_missingValues_namesEveryMissingValue() {
        let session = clientSession(order: IPay88TestData.order(amount: 0, lineItems: []), customer: nil)

        let missing = IPay88PaymentMethod.missingValues(
            for: IPay88TestData.paymentMethod(id: nil, options: nil), in: session, amount: 0
        )

        XCTAssertEqual(missing, [
            "configuration.id", "configuration.merchantId", "amount", "order.lineItems",
            "customer.firstName", "customer.lastName", "customer.emailAddress"
        ])
    }

    private func clientSession(order: ClientSession.Order, customer: ClientSession.Customer?) -> ClientSession.APIResponse {
        ClientSession.APIResponse(clientSessionId: "cs-1", paymentMethod: nil, order: order, customer: customer, testId: nil)
    }

    private func makeCheckoutScope() -> DefaultCheckoutScope {
        DefaultCheckoutScope(clientToken: TestData.Tokens.valid, settings: PrimerSettings(), navigator: CheckoutNavigator())
    }
}

@available(iOS 15.0, *)
private final class RepositoryFactory {
    private(set) var made: [MockIPay88Repository] = []

    func make() -> MockIPay88Repository {
        let repository = MockIPay88Repository()
        made.append(repository)
        return repository
    }
}
