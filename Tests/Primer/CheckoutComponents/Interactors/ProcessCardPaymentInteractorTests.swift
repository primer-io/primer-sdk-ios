//
//  ProcessCardPaymentInteractorTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
final class ProcessCardPaymentInteractorTests: XCTestCase {

    private var sut: ProcessCardPaymentInteractorImpl!
    private var mockRepository: MockHeadlessRepository!

    override func setUp() {
        super.setUp()
        mockRepository = MockHeadlessRepository()
        sut = ProcessCardPaymentInteractorImpl(repository: mockRepository)
    }

    override func tearDown() {
        sut = nil
        mockRepository = nil
        super.tearDown()
    }

    // MARK: - Success Tests

    func test_execute_withValidCardData_returnsPaymentResult() async throws {
        // Given
        let cardData = createTestCardData()
        mockRepository.paymentResultToReturn = PaymentResult(
            paymentId: "test-payment-123",
            status: .success
        )

        // When
        let result = try await sut.execute(cardData: cardData)

        // Then
        XCTAssertEqual(result.paymentId, "test-payment-123")
        XCTAssertEqual(result.status, .success)
    }

    func test_execute_callsRepositoryWithCorrectData() async throws {
        // Given
        let cardData = createTestCardData()
        mockRepository.paymentResultToReturn = PaymentResult(
            paymentId: "test-payment",
            status: .success
        )

        // When
        _ = try await sut.execute(cardData: cardData)

        // Then
        XCTAssertEqual(mockRepository.processCardPaymentCallCount, 1)
        XCTAssertEqual(mockRepository.lastCardNumber, cardData.cardNumber)
        XCTAssertEqual(mockRepository.lastCVV, cardData.cvv)
        XCTAssertEqual(mockRepository.lastExpiryMonth, cardData.expiryMonth)
        XCTAssertEqual(mockRepository.lastExpiryYear, cardData.expiryYear)
        XCTAssertEqual(mockRepository.lastCardholderName, cardData.cardholderName)
    }

    func test_execute_withSelectedNetwork_passesNetworkToRepository() async throws {
        // Given
        let cardData = CardPaymentData(
            cardNumber: TestData.CardNumbers.validVisa,
            cvv: TestData.CVV.valid3Digit,
            expiryMonth: "12",
            expiryYear: "2030",
            cardholderName: TestData.CardholderNames.valid,
            selectedNetwork: .visa,
            surchargeNetwork: .visa
        )
        mockRepository.paymentResultToReturn = PaymentResult(
            paymentId: "test-payment",
            status: .success
        )

        // When
        _ = try await sut.execute(cardData: cardData)

        // Then
        XCTAssertEqual(mockRepository.lastSelectedNetwork, .visa)
        XCTAssertEqual(mockRepository.lastSurchargeNetwork, .visa)
    }

    func test_execute_withoutPick_passesOnlyTheSurchargeNetwork() async throws {
        // Given: no pick; the card form shows Cartes Bancaires
        let cardData = CardPaymentData(
            cardNumber: TestData.CardNumbers.coBadgedCartesBancairesVisa,
            cvv: TestData.CVV.valid3Digit,
            expiryMonth: "12",
            expiryYear: "2030",
            cardholderName: TestData.CardholderNames.valid,
            selectedNetwork: nil,
            surchargeNetwork: .cartesBancaires
        )
        mockRepository.paymentResultToReturn = PaymentResult(paymentId: "test-payment", status: .success)

        // When
        _ = try await sut.execute(cardData: cardData)

        // Then
        XCTAssertNil(mockRepository.lastSelectedNetwork)
        XCTAssertEqual(mockRepository.lastSurchargeNetwork, .cartesBancaires)
    }

    func test_execute_passesThePaymentMethodTypeToTheRepository() async throws {
        var cardData = createTestCardData()
        cardData.paymentMethodType = PrimerPaymentMethodType.adyenBancontactCard.rawValue
        mockRepository.paymentResultToReturn = PaymentResult(paymentId: "test-payment", status: .success)

        _ = try await sut.execute(cardData: cardData)

        XCTAssertEqual(mockRepository.lastPaymentMethodType, PrimerPaymentMethodType.adyenBancontactCard.rawValue)
    }

    // MARK: - Error Tests

    func test_execute_whenPaymentFails_throwsError() async {
        // Given
        let cardData = createTestCardData()
        mockRepository.processCardPaymentError = TestError.networkFailure

        // When/Then
        do {
            _ = try await sut.execute(cardData: cardData)
            XCTFail("Expected error to be thrown")
        } catch {
            XCTAssertTrue(error is TestError)
        }
    }

    // MARK: - Helpers

    private func createTestCardData() -> CardPaymentData {
        CardPaymentData(
            cardNumber: TestData.CardNumbers.validVisa,
            cvv: TestData.CVV.valid3Digit,
            expiryMonth: "12",
            expiryYear: "2030",
            cardholderName: TestData.CardholderNames.valid,
            selectedNetwork: nil,
            surchargeNetwork: nil
        )
    }
}
