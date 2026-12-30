//
//  CardFormNetworkPickTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class CardFormNetworkPickTests: XCTestCase {

    private let detection = MockCardNetworkDetectionInteractor()

    override func setUp() async throws {
        try await super.setUp()
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_anotherCardNumber_dropsThePickedNetwork() async throws {
        let scope = try await makeScopeWithVisaPicked()

        scope.updateCardNumber(TestData.CardNumbers.validVisaAlternate)
        try await emit([.visa], to: scope)
        try await emit([.cartesBancaires, .visa], to: scope)

        XCTAssertEqual(scope.structuredState.selectedNetwork?.network, .cartesBancaires)
    }

    func test_retypingTheLastDigits_keepsThePickedNetwork() async throws {
        let scope = try await makeScopeWithVisaPicked()
        let number = TestData.CardNumbers.coBadgedCartesBancairesVisa

        scope.updateCardNumber(String(number.dropLast(4)))
        scope.updateCardNumber(number)
        try await emit([.cartesBancaires, .visa, .masterCard], to: scope)

        XCTAssertEqual(scope.structuredState.selectedNetwork?.network, .visa)
    }

    // MARK: - Helpers

    private func makeScopeWithVisaPicked() async throws -> DefaultCardFormScope {
        let scope = DefaultCardFormScope(
            checkoutScope: await ContainerTestHelpers.createMockCheckoutScope(),
            processCardPaymentInteractor: MockProcessCardPaymentInteractor(),
            cardNetworkDetectionInteractor: detection,
            analyticsInteractor: MockAnalyticsInteractor(),
            configurationService: MockConfigurationService.withDefaultConfiguration()
        )
        scope.waitForNetworkSelection = {}
        scope.updateCardNumber(TestData.CardNumbers.coBadgedCartesBancairesVisa)
        try await emit([.cartesBancaires, .visa], to: scope)
        scope.updateSelectedCardNetwork(CardNetwork.visa.rawValue)
        return scope
    }

    private func emit(_ networks: [CardNetwork], to scope: DefaultCardFormScope) async throws {
        detection.emitNetworks(networks)
        try await withTimeout(2.0) {
            while scope.structuredState.availableNetworks.map(\.network) != networks {
                try Task.checkCancellation()
                await Task.yield()
            }
        }
    }
}
