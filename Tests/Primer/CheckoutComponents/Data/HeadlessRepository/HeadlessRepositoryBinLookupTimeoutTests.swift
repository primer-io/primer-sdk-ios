//
//  HeadlessRepositoryBinLookupTimeoutTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
@MainActor
final class HeadlessRepositoryBinLookupTimeoutTests: XCTestCase {

    private let binLookup = StubCardValidationService()
    private let rawDataManagerFactory = MockRawDataManagerFactory()
    private lazy var repository = HeadlessRepositoryImpl(rawDataManagerFactory: rawDataManagerFactory, binLookup: binLookup)

    override func setUp() async throws {
        try await super.setUp()
        SDKSessionHelper.setUp(allowedCardNetworks: ["VISA"])
        binLookup.remoteMetadataNeverAnswers = true
        rawDataManagerFactory.createError = PrimerError.unknown(message: "Tokenization started")
        repository.binLookupTimeout = 0.2
    }

    override func tearDown() async throws {
        SDKSessionHelper.tearDown()
        try await super.tearDown()
    }

    func test_submit_withALookupThatNeverAnswers_tokenizesAfterTheCap() async throws {
        let payment = Task { try await pay(TestData.CardNumbers.validVisaAlternate) }

        try await withTimeout(2.0) {
            while self.rawDataManagerFactory.createCallCount == 0 {
                try Task.checkCancellation()
                await Task.yield()
            }
        }
        payment.cancel()

        XCTAssertEqual(binLookup.remoteMetadataRequests, [TestData.CardNumbers.validVisaAlternate])
    }

    func test_submit_withALookupThatNeverAnswers_stillRefusesACardWithNoAllowedNetwork() async throws {
        var outcome: Result<PaymentResult, Error>?
        let payment = Task { outcome = await Task { try await pay(TestData.CardNumbers.validAmex) }.result }

        try await withTimeout(2.0) {
            while outcome == nil {
                try Task.checkCancellation()
                await Task.yield()
            }
        }
        payment.cancel()

        guard case let .failure(error)? = outcome, case let .underlyingErrors(errors, _) = error as? PrimerError else {
            return XCTFail("Expected the unsupported card type, got \(String(describing: outcome))")
        }
        XCTAssertEqual((errors.first as? PrimerValidationError)?.errorId, TestData.ErrorCodes.unsupportedCardType)
        XCTAssertEqual(rawDataManagerFactory.createCallCount, 0)
    }

    private func pay(_ cardNumber: String) async throws -> PaymentResult {
        try await repository.processCardPayment(
            cardNumber: cardNumber,
            cvv: "737",
            expiryMonth: "03",
            expiryYear: "30",
            cardholderName: "Jane Doe",
            selectedNetwork: nil
        )
    }
}
