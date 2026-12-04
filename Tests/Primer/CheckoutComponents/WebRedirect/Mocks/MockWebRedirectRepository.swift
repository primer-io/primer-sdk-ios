//
//  MockWebRedirectRepository.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK

@available(iOS 15.0, *)
final class MockWebRedirectRepository: WebRedirectRepository {

    // MARK: - Configurable Return Values

    var tokenizeResult: Result<RedirectPayment, Error> = .success(RedirectPayment(
        redirectUrl: URL(string: "https://redirect.example.com")!,
        statusUrl: URL(string: "https://status.example.com")!,
        paymentId: "mock_payment_id"
    ))

    /// Set to finish the payment at creation instead of returning `tokenizeResult`.
    var completedAtCreation: PaymentResult?

    var openWebAuthResult: Result<URL, Error> = .success(URL(string: "https://callback.example.com")!)
    /// Runs while the page is open, before it returns `openWebAuthResult`.
    var onOpenWebAuthentication: (() async -> Void)?

    var pollResult: Result<String, Error> = .success("mock_resume_token")
    /// Runs while a poll request is in flight, before it returns `pollResult`.
    var onPollForCompletion: (() async -> Void)?

    var resumePaymentResult: Result<PaymentResult, Error> = .success(PaymentResult(
        paymentId: "mock_payment_id",
        status: .success,
        paymentMethodType: "ADYEN_SOFORT"
    ))

    // MARK: - Call Tracking

    private(set) var tokenizeCallCount = 0
    private(set) var openWebAuthCallCount = 0
    private(set) var pollCallCount = 0
    private(set) var resumePaymentCallCount = 0
    private(set) var cancelPollingCallCount = 0

    // MARK: - Captured Parameters

    private(set) var lastTokenizePaymentMethodType: String?
    private(set) var lastTokenizeSessionInfo: WebRedirectSessionInfo?
    private(set) var lastOpenWebAuthPaymentMethodType: String?
    private(set) var lastOpenWebAuthUrl: URL?
    private(set) var lastPollStatusUrl: URL?
    private(set) var lastResumePaymentMethodType: String?
    private(set) var lastResumeToken: String?

    // MARK: - WebRedirectRepository Protocol

    func tokenize(
        paymentMethodType: String,
        sessionInfo: WebRedirectSessionInfo
    ) async throws -> CreatedPayment<RedirectPayment> {
        tokenizeCallCount += 1
        lastTokenizePaymentMethodType = paymentMethodType
        lastTokenizeSessionInfo = sessionInfo

        if let completedAtCreation {
            return .completed(completedAtCreation)
        }

        switch tokenizeResult {
        case let .success(result):
            return .requiresAction(result)
        case let .failure(error):
            throw error
        }
    }

    func openWebAuthentication(paymentMethodType: String, url: URL) async throws -> URL {
        openWebAuthCallCount += 1
        lastOpenWebAuthPaymentMethodType = paymentMethodType
        lastOpenWebAuthUrl = url
        await onOpenWebAuthentication?()

        switch openWebAuthResult {
        case let .success(url):
            return url
        case let .failure(error):
            throw error
        }
    }

    func pollForCompletion(statusUrl: URL) async throws -> String {
        pollCallCount += 1
        lastPollStatusUrl = statusUrl
        await onPollForCompletion?()

        switch pollResult {
        case let .success(token):
            return token
        case let .failure(error):
            throw error
        }
    }

    func resumePayment(paymentMethodType: String, resumeToken: String) async throws -> PaymentResult {
        resumePaymentCallCount += 1
        lastResumePaymentMethodType = paymentMethodType
        lastResumeToken = resumeToken

        switch resumePaymentResult {
        case let .success(result):
            return result
        case let .failure(error):
            throw error
        }
    }

    func cancelPolling(paymentMethodType: String) {
        cancelPollingCallCount += 1
    }

    // MARK: - Test Helpers

    func reset() {
        tokenizeCallCount = 0
        openWebAuthCallCount = 0
        pollCallCount = 0
        resumePaymentCallCount = 0
        cancelPollingCallCount = 0

        lastTokenizePaymentMethodType = nil
        lastTokenizeSessionInfo = nil
        lastOpenWebAuthPaymentMethodType = nil
        lastOpenWebAuthUrl = nil
        lastPollStatusUrl = nil
        lastResumePaymentMethodType = nil
        lastResumeToken = nil

        tokenizeResult = .success(RedirectPayment(
            redirectUrl: URL(string: "https://redirect.example.com")!,
            statusUrl: URL(string: "https://status.example.com")!,
            paymentId: "mock_payment_id"
        ))
        completedAtCreation = nil
        openWebAuthResult = .success(URL(string: "https://callback.example.com")!)
        pollResult = .success("mock_resume_token")
        resumePaymentResult = .success(PaymentResult(
            paymentId: "mock_payment_id",
            status: .success,
            paymentMethodType: "ADYEN_SOFORT"
        ))
    }
}

/// Stands in for a transient registration and keeps every instance it made.
@available(iOS 15.0, *)
final class WebRedirectRepositoryFactory {
    private(set) var made: [MockWebRedirectRepository] = []

    func make() -> MockWebRedirectRepository {
        let repository = MockWebRedirectRepository()
        made.append(repository)
        return repository
    }
}
