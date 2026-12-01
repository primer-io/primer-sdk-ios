//
//  NolPayClient.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

/// The PrimerNolPaySDK calls CheckoutComponents makes, in Primer types, so nothing above it needs the SDK.
protocol NolPayClient {
    var isNFCAvailable: Bool { get }
    func linkedCards(mobileNumber: String, countryCode: String) async throws -> [String]
    func scanCard() async throws -> String
    func linkToken(for cardNumber: String) async throws -> String
    func sendLinkOTP(mobileNumber: String, countryCode: String, linkToken: String) async throws
    func linkCard(otp: String, linkToken: String) async throws
    func requestPayment(cardNumber: String, transactionNo: String) async throws
}
