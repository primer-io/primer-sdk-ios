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
    private let binLookup = StubCardValidationService()
    private let rawDataManagerFactory = MockRawDataManagerFactory()
    private let bancontact = PrimerPaymentMethodType.adyenBancontactCard.rawValue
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

    func test_bancontactForm_cardReadAsMaestro_showsNoError() async {
        let (scope, coordinator) = await makeField(paymentMethodType: bancontact)

        type(TestData.CardNumbers.bancontact, with: coordinator)
        await leaveField(with: coordinator)

        XCTAssertNil(errorMessage)
        XCTAssertTrue(isValid)
        XCTAssertNil(scope.getFieldError(.cardNumber))
    }

    func test_cardForm_cardReadAsMaestro_keepsTheUnsupportedError() async {
        let (scope, coordinator) = await makeField()

        type(TestData.CardNumbers.bancontact, with: coordinator)
        await leaveField(with: coordinator)

        XCTAssertFalse(isValid)
        XCTAssertEqual(cardNumberErrorCode(in: scope), TestData.ErrorCodes.unsupportedCardType)
    }

    // MARK: - Submit

    func test_merchantSubmit_cardWithNoAllowedNetwork_isRejectedBeforeTokenization() async throws {
        let (scope, checkoutScope) = await makeSubmittingScope(binNetworks: [.visa])
        fill(scope, cardNumber: TestData.CardNumbers.validVisaAlternate)
        XCTAssertFalse(scope.structuredState.isValid)

        await scope.performSubmit()

        XCTAssertEqual(rawDataManagerFactory.createCallCount, 0)
        assertRejectedAsUnsupported(checkoutScope)
    }

    func test_submit_cardPastedOverAnAllowedOne_isCheckedWithItsOwnNetworks() async throws {
        let (scope, checkoutScope) = await makeSubmittingScope(binNetworks: [.visa])
        fill(scope, cardNumber: TestData.CardNumbers.coBadgedCartesBancairesVisa)
        try await emit([.cartesBancaires], to: scope)
        scope.updateValidationState(cardNumber: true, cvv: true, expiry: true, cardholderName: true)

        // Submitted before detection answers for the pasted number, so the form still shows the old one's networks.
        scope.updateCardNumber(TestData.CardNumbers.validVisaAlternate)
        await scope.performSubmit()

        XCTAssertEqual(scope.structuredState.availableNetworks.map(\.network), [.cartesBancaires])
        XCTAssertEqual(binLookup.remoteMetadataRequests, [TestData.CardNumbers.validVisaAlternate])
        XCTAssertEqual(rawDataManagerFactory.createCallCount, 0)
        assertRejectedAsUnsupported(checkoutScope)
    }

    func test_submit_coBadgedCardBeforeItsNetworksShow_isPaid() async throws {
        let (scope, _) = await makeSubmittingScope(binNetworks: [.visa, .cartesBancaires])
        fill(scope, cardNumber: TestData.CardNumbers.coBadgedCartesBancairesVisa)

        await scope.performSubmit()

        XCTAssertEqual(rawDataManagerFactory.createCallCount, 1)
    }

    func test_bancontactSubmit_cardReadAsMaestro_reachesTokenization() async {
        let (scope, _) = await makeSubmittingScope(binNetworks: [.maestro], paymentMethodType: bancontact)
        fill(scope, cardNumber: TestData.CardNumbers.bancontact)

        await scope.performSubmit()

        XCTAssertEqual(rawDataManagerFactory.createCallCount, 1)
    }

    func test_cardSubmit_cardReadAsMaestro_isRejectedBeforeTokenization() async {
        let (scope, checkoutScope) = await makeSubmittingScope(binNetworks: [.maestro])
        fill(scope, cardNumber: TestData.CardNumbers.bancontact)

        await scope.performSubmit()

        XCTAssertEqual(rawDataManagerFactory.createCallCount, 0)
        assertRejectedAsUnsupported(checkoutScope)
    }

    // MARK: - Helpers

    private func makeField(
        paymentMethodType: String = PrimerPaymentMethodType.paymentCard.rawValue
    ) async -> (DefaultCardFormScope, CardNumberTextField.Coordinator) {
        let scope = DefaultCardFormScope(
            checkoutScope: await ContainerTestHelpers.createMockCheckoutScope(),
            presentationContext: .fromPaymentSelection,
            paymentMethodType: paymentMethodType,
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

    /// Pays through the real repository, whose BIN lookup answers `binNetworks` and whose tokenization never starts.
    private func makeSubmittingScope(
        binNetworks: [CardNetwork],
        paymentMethodType: String = PrimerPaymentMethodType.paymentCard.rawValue
    ) async -> (DefaultCardFormScope, DefaultCheckoutScope) {
        binLookup.stubbedMetadata = PrimerCardNumberEntryMetadata(
            source: .remote,
            selectableCardNetworks: nil,
            detectedCardNetworks: binNetworks.map(PrimerCardNetwork.init(network:))
        )
        rawDataManagerFactory.createError = PrimerError.unknown(message: "Tokenization started")
        let repository = HeadlessRepositoryImpl(rawDataManagerFactory: rawDataManagerFactory, binLookup: binLookup)
        let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
        let scope = DefaultCardFormScope(
            checkoutScope: checkoutScope,
            paymentMethodType: paymentMethodType,
            processCardPaymentInteractor: ProcessCardPaymentInteractorImpl(repository: repository),
            cardNetworkDetectionInteractor: detection,
            analyticsInteractor: MockAnalyticsInteractor(),
            configurationService: MockConfigurationService.withDefaultConfiguration()
        )
        return (scope, checkoutScope)
    }

    private func fill(_ scope: DefaultCardFormScope, cardNumber: String) {
        scope.updateCardNumber(cardNumber)
        scope.updateExpiryDate("03/30")
        scope.updateCvv("737")
        scope.updateCardholderName("Jane Doe")
    }

    private func assertRejectedAsUnsupported(_ checkoutScope: DefaultCheckoutScope, line: UInt = #line) {
        guard case let .failure(.underlyingErrors(errors, _), _) = checkoutScope.navigationState,
              case let .invalidCardType(message, _) = errors.first as? PrimerValidationError
        else { return XCTFail("Expected the unsupported card type, got \(checkoutScope.navigationState)", line: line) }
        XCTAssertEqual((errors.first as? PrimerValidationError)?.errorId, TestData.ErrorCodes.unsupportedCardType, line: line)
        XCTAssertEqual(message, CheckoutComponentsStrings.formErrorCardTypeNotSupported, line: line)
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
