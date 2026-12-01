//
//  MockNolPayClient.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@testable import PrimerSDK

final class MockNolPayClient: NolPayClient {

    var isNFCAvailable = true
    var cards = ["0011223344", "5566778899"]
    var scannedCard = "0011223344"
    var error: Error?

    private(set) var calls: [String] = []

    func linkedCards(mobileNumber: String, countryCode: String) async throws -> [String] {
        try record("linkedCards(\(countryCode) \(mobileNumber))")
        return cards
    }

    func scanCard() async throws -> String {
        try record("scanCard")
        return scannedCard
    }

    func linkToken(for cardNumber: String) async throws -> String {
        try record("linkToken(\(cardNumber))")
        return "link-token"
    }

    func sendLinkOTP(mobileNumber: String, countryCode: String, linkToken: String) async throws {
        try record("sendLinkOTP(\(countryCode) \(mobileNumber) \(linkToken))")
    }

    func linkCard(otp: String, linkToken: String) async throws {
        try record("linkCard(\(otp) \(linkToken))")
    }

    func requestPayment(cardNumber: String, transactionNo: String) async throws {
        try record("requestPayment(\(cardNumber) \(transactionNo))")
    }

    private func record(_ call: String) throws {
        calls.append(call)
        if let error { throw error }
    }
}
