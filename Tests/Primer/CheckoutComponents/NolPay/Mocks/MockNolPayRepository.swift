//
//  MockNolPayRepository.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK

@available(iOS 15.0, *)
final class MockNolPayRepository: NolPayRepository {

    static let phoneNumber = NolPayPhoneNumber(countryCode: "+971", nationalNumber: "501234567")
    static let payment = NolPayPayment(
        paymentId: "pay_nol",
        transactionNo: "txn-1",
        redirectUrl: URL(string: "https://localhost/nol/redirect")!,
        statusUrl: URL(string: "https://localhost/nol/status")!,
        checkoutData: PrimerCheckoutData(
            payment: PrimerCheckoutDataPayment(id: "pay_nol", orderId: "order-1", paymentFailureReason: nil, status: "PENDING")
        )
    )

    var isNFCAvailable = true
    var phoneNumberResult: Result<NolPayPhoneNumber?, Error> = .success(phoneNumber)
    var cardsResult: Result<[String], Error> = .success(["0011223344"])
    var startLinkingResult: Result<String, Error> = .success("link-token")
    var linkCardError: Error?
    var createPaymentResult: Result<NolPayPayment, Error> = .success(payment)
    var requestPaymentError: Error?
    var whileListingCards: (@MainActor () -> Void)?
    var completePaymentResult: Result<PaymentResult, Error> = .success(PaymentResult(paymentId: "pay_nol", status: .success))
    var whileCreatingPayment: (@MainActor () -> Void)?
    var whileCompletingPayment: (@MainActor () -> Void)?
    /// Keeps `requestPayment` waiting, as the NFC sheet does, until `releaseHeldPayment()`.
    var holdsRequestPayment = false
    /// Keeps `completePayment` waiting, as the poll and the resume do, until `releaseHeldPayment()`.
    var holdsCompletePayment = false
    private var held: CheckedContinuation<Void, Never>?

    private(set) var calls: [String] = []
    private(set) var validatedNumbers: [String] = []
    private(set) var linkedOtps: [(otp: String, linkToken: String)] = []
    private(set) var paidCards: [String] = []
    private(set) var cancelPollingCallCount = 0

    func validatePhoneNumber(_ phoneNumber: String) async throws -> NolPayPhoneNumber? {
        calls.append("validatePhoneNumber")
        validatedNumbers.append(phoneNumber)
        return try phoneNumberResult.get()
    }

    func linkedCards(for phoneNumber: NolPayPhoneNumber) async throws -> [String] {
        calls.append("linkedCards")
        await whileListingCards?()
        return try cardsResult.get()
    }

    func startLinking(for phoneNumber: NolPayPhoneNumber) async throws -> String {
        calls.append("startLinking")
        return try startLinkingResult.get()
    }

    func linkCard(otp: String, linkToken: String) async throws {
        calls.append("linkCard")
        linkedOtps.append((otp, linkToken))
        if let linkCardError { throw linkCardError }
    }

    func createPayment(cardNumber: String, phoneNumber: NolPayPhoneNumber) async throws -> NolPayPayment {
        calls.append("createPayment")
        paidCards.append(cardNumber)
        await whileCreatingPayment?()
        // As in NolPayRepositoryImpl, a cancelled paying task creates nothing.
        if Task.isCancelled { throw PrimerError.cancelled(paymentMethodType: "NOL_PAY") }
        return try createPaymentResult.get()
    }

    func requestPayment(_ payment: NolPayPayment, cardNumber: String) async throws {
        calls.append("requestPayment")
        if holdsRequestPayment { await withCheckedContinuation { held = $0 } }
        if let requestPaymentError { throw requestPaymentError }
    }

    func completePayment(_ payment: NolPayPayment) async throws -> PaymentResult {
        calls.append("completePayment")
        await whileCompletingPayment?()
        if holdsCompletePayment { await withCheckedContinuation { held = $0 } }
        return try completePaymentResult.get()
    }

    func releaseHeldPayment() {
        held?.resume()
        held = nil
    }

    func cancelPolling() {
        cancelPollingCallCount += 1
    }
}
