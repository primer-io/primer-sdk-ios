//
//  RetailOutletsRegistrationTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// The backend serves Xendit retail outlets as a native method, so it lists only when CC registers it.
@available(iOS 15.0, *)
@MainActor
final class RetailOutletsRegistrationTests: XCTestCase {

    private let retailOutlets = Mocks.PaymentMethods.xenditPaymentMethod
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

    func test_launch_withCardAndRetailOutlets_listsRetailOutlets() async throws {
        sut = try await makeSettledScope(paymentMethods: [Mocks.PaymentMethods.paymentCardPaymentMethod, retailOutlets])

        XCTAssertEqual(sut.navigationState, .paymentMethodSelection)
        XCTAssertTrue(sut.availablePaymentMethods.map(\.type).contains(retailOutlets.type))
    }

    func test_launch_withOnlyRetailOutlets_opensTheOutletList() async throws {
        sut = try await makeSettledScope(paymentMethods: [retailOutlets])

        await waitUntil { self.repository.fetchCallCount > 0 }
        XCTAssertEqual(sut.navigationState, .paymentMethod(retailOutlets.type))
        XCTAssertEqual(repository.fetchCallCount, 1)
        XCTAssertTrue(repository.paidOutletIds.isEmpty)
    }

    func test_register_addsTheRetailOutletsType() {
        RetailOutletsPaymentMethod.register()

        XCTAssertTrue(PaymentMethodRegistry.shared.registeredTypes.contains("XENDIT_RETAIL_OUTLETS"))
    }

    private func makeSettledScope(paymentMethods: [PrimerPaymentMethod]) async throws -> DefaultCheckoutScope {
        SDKSessionHelper.setUp(withPaymentMethods: paymentMethods)
        let container = try await ContainerTestHelpers.createTestContainer(
            apiConfiguration: PrimerAPIConfigurationModule.apiConfiguration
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
