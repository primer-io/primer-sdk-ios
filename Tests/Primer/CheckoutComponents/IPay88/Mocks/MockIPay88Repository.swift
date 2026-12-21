//
//  MockIPay88Repository.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK

@available(iOS 15.0, *)
final class MockIPay88Repository: IPay88Repository {

    var createPaymentResult: Result<CreatedPayment<IPay88Payment>, Error> = .success(.requiresAction(MockIPay88Repository.payment))
    var showPaymentPageResult: Result<String, Error> = .success("resume-token")
    var resumePaymentResult: Result<PaymentResult, Error> = .success(
        PaymentResult(paymentId: "pay_ipay88", status: .success, paymentMethodType: IPay88TestData.type)
    )
    private(set) var calls: [String] = []

    static let payment = IPay88Payment(
        request: IPay88PaymentRequest(
            merchantCode: "M1", paymentId: "2", refNo: "ref", amount: "1.00", currency: "MYR", prodDesc: "",
            userName: "Ali Tan", userEmail: "ali@example.com", remark: nil, country: "MY",
            backendPostURL: "https://localhost/callback", actionType: ""
        ),
        statusUrl: URL(string: IPay88TestData.statusUrl)!,
        checkoutData: TestData.createdPayment()
    )

    func createPayment() async throws -> CreatedPayment<IPay88Payment> {
        calls.append("createPayment")
        return try createPaymentResult.get()
    }

    func showPaymentPage(for payment: IPay88Payment) async throws -> String {
        calls.append("showPaymentPage")
        return try showPaymentPageResult.get()
    }

    func resumePayment(resumeToken: String) async throws -> PaymentResult {
        calls.append("resumePayment:\(resumeToken)")
        return try resumePaymentResult.get()
    }

    func cancelPolling(paymentMethodType: String) {
        calls.append("cancelPolling")
    }
}
