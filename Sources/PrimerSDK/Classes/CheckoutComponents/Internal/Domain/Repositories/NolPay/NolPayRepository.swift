//
//  NolPayRepository.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

struct NolPayPhoneNumber: Equatable {
    let countryCode: String
    let nationalNumber: String
}

@available(iOS 15.0, *)
struct NolPayPayment {
    let paymentId: String
    let transactionNo: String
    let redirectUrl: URL
    let statusUrl: URL
    let checkoutData: PrimerCheckoutData
}

@available(iOS 15.0, *)
protocol NolPayRepository {
    var isNFCAvailable: Bool { get }
    /// `nil` when the number is not valid.
    func validatePhoneNumber(_ phoneNumber: String) async throws -> NolPayPhoneNumber?
    /// Card numbers linked to the phone number.
    func linkedCards(for phoneNumber: NolPayPhoneNumber) async throws -> [String]
    /// Scans a card and texts the linking code to the phone number. Returns the link token.
    func startLinking(for phoneNumber: NolPayPhoneNumber) async throws -> String
    func linkCard(otp: String, linkToken: String) async throws
    func createPayment(cardNumber: String, phoneNumber: NolPayPhoneNumber) async throws -> NolPayPayment
    /// The NFC tap that pays.
    func requestPayment(_ payment: NolPayPayment, cardNumber: String) async throws
    func completePayment(_ payment: NolPayPayment) async throws -> PaymentResult
    func cancelPolling()
}
