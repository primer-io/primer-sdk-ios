//
//  SelectionScopeVaultErrorTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// A failed saved-methods load must reach the merchant without failing the checkout.
@available(iOS 15.0, *)
@MainActor
final class SelectionScopeVaultErrorTests: XCTestCase {

    private var checkoutScope: DefaultCheckoutScope!
    private var repository: MockHeadlessRepository!
    private var sut: DefaultPaymentMethodSelectionScope!

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
        checkoutScope = try await ContainerTestHelpers.createSettledCheckoutScope()
        let repository = MockHeadlessRepository()
        self.repository = repository
        let container = try await ContainerTestHelpers.createTestContainer()
        _ = try? await container.register(HeadlessRepository.self).asSingleton().with { _ in repository }
        await DIContainer.setContainer(container)
    }

    override func tearDown() async throws {
        sut = nil
        repository = nil
        checkoutScope = nil
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_refreshVaultedPaymentMethods_repositoryThrows_publishesTheError() async throws {
        // Given
        repository.fetchVaultedPaymentMethodsError = TestError.networkFailure
        let checkoutStateBefore = checkoutScope.currentState

        // When
        sut = makeSut()
        try? await withTimeout(2.0) { [self] in
            while sut.vaultedPaymentMethodsError == nil, !Task.isCancelled { await Task.yield() }
        }

        // Then
        XCTAssertNotNil(sut.vaultedPaymentMethodsError)
        XCTAssertTrue(sut.vaultedPaymentMethods.isEmpty)
        XCTAssertEqual(checkoutScope.currentState, checkoutStateBefore)

        // When — a retry builds a new selection scope on the same checkout scope, as `refresh()` does
        repository.fetchVaultedPaymentMethodsError = nil
        repository.vaultedPaymentMethodsToReturn = [makeVaultedPaymentMethod()]
        sut = makeSut()

        // Then
        XCTAssertNil(sut.vaultedPaymentMethodsError)
        try await withTimeout(2.0) { [self] in
            while sut.vaultedPaymentMethods.isEmpty, !Task.isCancelled { await Task.yield() }
        }
        XCTAssertNil(sut.vaultedPaymentMethodsError)
        XCTAssertEqual(sut.vaultedPaymentMethods.map(\.id), ["vault_1"])
    }

    func test_refreshVaultedPaymentMethods_emptyList_publishesNoError() async throws {
        // Given
        repository.vaultedPaymentMethodsToReturn = []
        sut = makeSut()
        try await withTimeout(2.0) { [self] in
            while repository.fetchVaultedPaymentMethodsCallCount < 1, !Task.isCancelled { await Task.yield() }
        }

        // When
        await sut.refreshVaultedPaymentMethods()

        // Then
        XCTAssertNil(sut.vaultedPaymentMethodsError)
        XCTAssertTrue(sut.vaultedPaymentMethods.isEmpty)
    }

    private func makeSut() -> DefaultPaymentMethodSelectionScope {
        DefaultPaymentMethodSelectionScope(checkoutScope: checkoutScope)
    }

    private func makeVaultedPaymentMethod() -> PrimerHeadlessUniversalCheckout.VaultedPaymentMethod {
        let data = try! JSONSerialization.data(withJSONObject: ["last4Digits": "4242"]) // swiftlint:disable:this force_try
        let instrumentData = try! JSONDecoder().decode( // swiftlint:disable:this force_try
            Response.Body.Tokenization.PaymentInstrumentData.self,
            from: data
        )
        return PrimerHeadlessUniversalCheckout.VaultedPaymentMethod(
            id: "vault_1",
            paymentMethodType: PrimerPaymentMethodType.paymentCard.rawValue,
            paymentInstrumentType: .paymentCard,
            paymentInstrumentData: instrumentData,
            analyticsId: "analytics_vault_1"
        )
    }
}
