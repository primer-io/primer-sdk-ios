//
//  CardNumberAllowedNetworksTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

@available(iOS 15.0, *)
@MainActor
final class CardNumberAllowedNetworksTests: XCTestCase {

    private var text = ""
    private var cardNetwork: CardNetwork = .unknown
    private var isValid = false
    private var errorMessage: String?
    private var isFocused = false
    private let detection = MockCardNetworkDetectionInteractor()
    private lazy var field = SecureTextField()

    override func setUp() async throws {
        try await super.setUp()
        SDKSessionHelper.setUp(allowedCardNetworks: ["CARTES_BANCAIRES"])
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_coBadgedCard_withOnlyItsSecondNetworkAllowed_showsNoError() async throws {
        let (scope, coordinator) = await makeField()

        type(TestData.CardNumbers.coBadgedCartesBancairesVisa, with: coordinator)
        try await emit([.cartesBancaires], to: scope)
        await leaveField(with: coordinator)

        XCTAssertNil(errorMessage)
        XCTAssertTrue(isValid)
        XCTAssertNil(scope.getFieldError(.cardNumber))
    }

    func test_cardWithNoAllowedNetwork_keepsTheUnsupportedError() async throws {
        let (scope, coordinator) = await makeField()

        type(TestData.CardNumbers.validVisaAlternate, with: coordinator)
        try await emit([.visa], to: scope)
        await leaveField(with: coordinator)

        XCTAssertNotNil(errorMessage)
        XCTAssertFalse(isValid)
        XCTAssertEqual(cardNumberErrorCode(in: scope), TestData.ErrorCodes.unsupportedCardType)
    }

    func test_binNetworksArrivingAfterTheShopperLeft_clearTheError() async throws {
        let (scope, coordinator) = await makeField()
        type(TestData.CardNumbers.coBadgedCartesBancairesVisa, with: coordinator)
        await leaveField(with: coordinator)
        XCTAssertEqual(cardNumberErrorCode(in: scope), TestData.ErrorCodes.unsupportedCardType)

        try await emit([.cartesBancaires], to: scope)
        coordinator.availableNetworksDidChange([.cartesBancaires])
        await drainMainQueue()

        XCTAssertNil(errorMessage)
        XCTAssertTrue(isValid)
        XCTAssertNil(scope.getFieldError(.cardNumber))
    }

    func test_binNetworksArrivingWhileTyping_validateWithoutShowingAnError() async throws {
        let (scope, coordinator) = await makeField()
        type(TestData.CardNumbers.coBadgedCartesBancairesVisa, with: coordinator)

        try await emit([.cartesBancaires], to: scope)
        coordinator.availableNetworksDidChange([.cartesBancaires])
        await drainMainQueue()

        XCTAssertTrue(isValid)
        XCTAssertNil(errorMessage)
    }

    func test_cardPastedOverAnAllowedOne_isCheckedOnceTheOldNetworksClear() async throws {
        let (scope, coordinator) = await makeField()
        type(TestData.CardNumbers.coBadgedCartesBancairesVisa, with: coordinator)
        try await emit([.cartesBancaires], to: scope)
        coordinator.availableNetworksDidChange([.cartesBancaires])
        await leaveField(with: coordinator)
        XCTAssertTrue(isValid)

        paste(TestData.CardNumbers.validVisaAlternate, with: coordinator)
        try await emit([], to: scope)
        coordinator.availableNetworksDidChange([])
        await drainMainQueue()

        XCTAssertFalse(isValid)
        XCTAssertEqual(cardNumberErrorCode(in: scope), TestData.ErrorCodes.unsupportedCardType)
    }

    // MARK: - Helpers

    private func makeField() async -> (DefaultCardFormScope, CardNumberTextField.Coordinator) {
        let scope = DefaultCardFormScope(
            checkoutScope: await ContainerTestHelpers.createMockCheckoutScope(),
            presentationContext: .fromPaymentSelection,
            processCardPaymentInteractor: MockProcessCardPaymentInteractor(),
            validateInputInteractor: MockValidateInputInteractor(),
            cardNetworkDetectionInteractor: detection,
            analyticsInteractor: MockAnalyticsInteractor(),
            configurationService: MockConfigurationService.withDefaultConfiguration()
        )
        let coordinator = CardNumberTextField.Coordinator(
            scope: scope,
            validationService: DefaultValidationService(),
            cardNumber: binding(\.text),
            cardNetwork: binding(\.cardNetwork),
            isValid: binding(\.isValid),
            errorMessage: binding(\.errorMessage),
            isFocused: binding(\.isFocused)
        )
        return (scope, coordinator)
    }

    private func type(_ digits: String, with coordinator: CardNumberTextField.Coordinator) {
        let formatted = CardNumberFormatter.format(text, for: cardNetwork)
        field.internalText = formatted
        _ = coordinator.textField(field, shouldChangeCharactersIn: NSRange(location: formatted.count, length: 0), replacementString: digits)
    }

    private func paste(_ digits: String, with coordinator: CardNumberTextField.Coordinator) {
        let formatted = CardNumberFormatter.format(text, for: cardNetwork)
        field.internalText = formatted
        _ = coordinator.textField(field, shouldChangeCharactersIn: NSRange(location: 0, length: formatted.count), replacementString: digits)
    }

    private func emit(_ networks: [CardNetwork], to scope: DefaultCardFormScope) async throws {
        detection.emitNetworks(networks)
        try await withTimeout(2.0) {
            while scope.structuredState.availableNetworks.map(\.network) != networks { await Task.yield() }
        }
    }

    private func leaveField(with coordinator: CardNumberTextField.Coordinator) async {
        coordinator.textFieldDidEndEditing(field)
        await drainMainQueue()
    }

    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private func cardNumberErrorCode(in scope: DefaultCardFormScope) -> String? {
        scope.structuredState.fieldErrors.first { $0.fieldType == .cardNumber }?.errorCode
    }

    private func binding<Value>(_ keyPath: ReferenceWritableKeyPath<CardNumberAllowedNetworksTests, Value>) -> Binding<Value> {
        Binding(get: { self[keyPath: keyPath] }, set: { self[keyPath: keyPath] = $0 })
    }
}
