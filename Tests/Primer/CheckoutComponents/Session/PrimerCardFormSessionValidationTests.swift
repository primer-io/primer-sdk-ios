//
//  PrimerCardFormSessionValidationTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

/// A merchant who draws their own card fields feeds them only through the session setters, so the setters are
/// what validates those fields.
@available(iOS 15.0, *)
@MainActor
final class PrimerCardFormSessionValidationTests: XCTestCase {

    private let detection = MockCardNetworkDetectionInteractor()
    // Sleeping, unlike yielding, ends a wait that withTimeout cancels.
    private let pollInterval: UInt64 = 10_000_000

    override func setUp() async throws {
        try await super.setUp()
        SDKSessionHelper.setUp()
    }

    override func tearDown() async throws {
        SDKSessionHelper.tearDown()
        try await super.tearDown()
    }

    func test_setters_withoutSDKFields_validateTheCard() async {
        let (scope, session) = await makeSession()

        fillValidCard(session)

        XCTAssertTrue(scope.structuredState.isValid)
        XCTAssertTrue(scope.structuredState.fieldErrors.isEmpty)

        session.updateCvv(TestData.CVV.tooShort)

        XCTAssertFalse(scope.structuredState.isValid)
        XCTAssertEqual(scope.structuredState.fieldErrors.map(\.fieldType), [.cvv])
        XCTAssertEqual(errorCode(.cvv, in: scope), TestData.ErrorCodes.invalidCVV)
    }

    func test_invalidValues_publishAnErrorForEachField() async {
        let (scope, session) = await makeSession()

        session.updateCardNumber(TestData.CardNumbers.invalidLuhn)
        session.updateExpiryDate("13/30")
        session.updateCvv(TestData.CVV.tooShort)
        session.updateCardholderName("J")

        XCTAssertEqual(
            Set(scope.structuredState.fieldErrors.map(\.fieldType)),
            [.cardNumber, .expiryDate, .cvv, .cardholderName]
        )
        XCTAssertFalse(scope.structuredState.isValid)
    }

    func test_emptyValue_clearsTheErrorAndStaysInvalid() async {
        let (scope, session) = await makeSession()
        session.updateCvv(TestData.CVV.tooShort)
        XCTAssertTrue(scope.structuredState.hasError(for: .cvv))

        session.updateCvv(TestData.CVV.empty)

        XCTAssertFalse(scope.structuredState.hasError(for: .cvv))
        XCTAssertFalse(scope.fieldValidationStates.cvv)
    }

    func test_amexCvvSetBeforeTheNumber_turnsValidWithTheNumber() async throws {
        let (scope, session) = await makeSession()
        session.updateCvv(TestData.CVV.valid4Digit)
        XCTAssertTrue(scope.structuredState.hasError(for: .cvv))

        session.updateCardNumber(TestData.CardNumbers.validAmex)

        XCTAssertTrue(scope.fieldValidationStates.cvv)
        XCTAssertFalse(scope.structuredState.hasError(for: .cvv))

        try await emit([.amex], to: scope)

        XCTAssertTrue(scope.fieldValidationStates.cvv)
        XCTAssertFalse(scope.structuredState.hasError(for: .cvv))
    }

    func test_coBadgedCard_withOnlyItsSecondNetworkAllowed_turnsValidWhenTheBINNetworksArrive() async throws {
        SDKSessionHelper.setUp(allowedCardNetworks: ["CARTES_BANCAIRES"])
        let (scope, session) = await makeSession()

        session.updateCardNumber(TestData.CardNumbers.coBadgedCartesBancairesVisa)
        XCTAssertEqual(errorCode(.cardNumber, in: scope), TestData.ErrorCodes.unsupportedCardType)

        try await emit([.cartesBancaires, .visa], to: scope)

        XCTAssertTrue(scope.fieldValidationStates.cardNumber)
        XCTAssertFalse(scope.structuredState.hasError(for: .cardNumber))
    }

    func test_cardholderNameTurnedOff_isNeitherValidatedNorRequired() async {
        let configuration = MockConfigurationService.withDefaultConfiguration()
        let options = try? JSONDecoder().decode(
            PrimerAPIConfiguration.CheckoutModule.CardInformationOptions.self,
            from: Data(#"{"cardHolderName":false}"#.utf8)
        )
        configuration.checkoutModules = [.init(type: "CARD_INFORMATION", requestUrlStr: nil, options: options)]
        let (scope, session) = await makeSession(configurationService: configuration)

        session.updateCardNumber(TestData.CardNumbers.validVisa)
        session.updateExpiryDate("12/30")
        session.updateCvv(TestData.CVV.valid3Digit)
        session.updateCardholderName("J")

        XCTAssertTrue(scope.structuredState.isValid)
        XCTAssertFalse(scope.structuredState.hasError(for: .cardholderName))
    }

    func test_setterOnlyCard_sendsSelectionAndDetailsEntered() async throws {
        let analytics = MockTrackingAnalyticsInteractor()
        let (_, session) = await makeSession(analytics: analytics)

        fillValidCard(session)

        try await withTimeout(2.0) { [pollInterval] in
            while await !analytics.hasTracked(.paymentDetailsEntered) { try await Task.sleep(nanoseconds: pollInterval) }
        }
        let tracksSelection = await analytics.hasTracked(.paymentMethodSelection)
        XCTAssertTrue(tracksSelection)
    }

    // MARK: - Helpers

    private func makeSession(
        configurationService: ConfigurationService = MockConfigurationService.withDefaultConfiguration(),
        analytics: CheckoutComponentsAnalyticsInteractorProtocol = MockAnalyticsInteractor()
    ) async -> (DefaultCardFormScope, PrimerCardFormSession) {
        let scope = DefaultCardFormScope(
            checkoutScope: await ContainerTestHelpers.createMockCheckoutScope(),
            processCardPaymentInteractor: MockProcessCardPaymentInteractor(),
            validateInputInteractor: MockValidateInputInteractor(),
            cardNetworkDetectionInteractor: detection,
            analyticsInteractor: analytics,
            configurationService: configurationService
        )
        scope.waitForNetworkSelection = {}
        return (scope, PrimerCardFormSession(scope: scope))
    }

    private func fillValidCard(_ session: PrimerCardFormSession) {
        session.updateCardNumber(TestData.CardNumbers.validVisa)
        session.updateExpiryDate("12/30")
        session.updateCvv(TestData.CVV.valid3Digit)
        session.updateCardholderName("John Doe")
    }

    private func emit(_ networks: [CardNetwork], to scope: DefaultCardFormScope) async throws {
        detection.emitNetworks(networks)
        try await withTimeout(2.0) { [pollInterval] in
            while scope.structuredState.availableNetworks.map(\.network) != networks { try await Task.sleep(nanoseconds: pollInterval) }
        }
    }

    private func errorCode(_ field: PrimerInputElementType, in scope: DefaultCardFormScope) -> String? {
        scope.structuredState.fieldErrors.first { $0.fieldType == field }?.errorCode
    }
}
